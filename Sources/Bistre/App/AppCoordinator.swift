import BistreCore
import Cocoa

final class AppCoordinator: NSObject {
    let logBuffer: LogRingBuffer
    let processManager: BackendProcessManager
    let invokeUpdater: InvokeUpdater
    let healthMonitor: HealthMonitor
    let systemEvents: SystemEventMonitor
    let mainWindowController: MainWebWindowController
    private var console: ConsoleWindowController?
    private var preferences: PreferencesWindowController?
    var hasPendingWrite: Bool { preferences?.hasPendingWrite == true }
    let logPresentation = LogPresentation()
    let statusBarController: StatusBarController
    let installFlow: InvokeInstallFlow
    let updateScheduler: UpdateScheduler

    var state: ServiceState = .idle {
        didSet {
            if state != oldValue {
                if !state.isHealthy {
                    resetQueueActivity()
                    telemetryTracker = RuntimeTelemetryTracker()
                    mainWindowController.toasts.dismissWarning()
                    metricsQueue.async { [weak self] in
                        self?.metricsTracker.reset()
                    }
                }
                logPresentation.setState(state, tracker: telemetryTracker)
                syncHealthPollingCadence()
                syncUIWithState()
            }
        }
    }

    var queueState: QueueActivityState = .idle {
        didSet {
            if queueState != oldValue {
                if case .busy = queueState {
                    // Keep step progress while busy
                } else {
                    telemetryTracker.clearStepProgress()
                }
                syncPowerAssertion()
                syncHealthPollingCadence()
                syncUIWithState()
            }
        }
    }

    private var lastBusyReading = Date.distantPast
    var baselineCompletedCount: Int?
    var logSubscriptionId: UUID?
    var runtime: RuntimeSession? {
        didSet { if oldValue?.id != runtime?.id { runningOutputs = nil } }
    }
    var runningOutputs: String?
    var external: ExternalService?
    var operationInFlight = false
    var healthFailures = 0
    var workbenchQueue: (status: QueueBusyStatus, time: Date)?
    var active: RuntimeSession { runtime ?? RuntimeSession() }
    weak var actualSizeMenuItem: NSMenuItem?
    private var telemetryTracker = RuntimeTelemetryTracker()
    private var lastBusySwapCheckAt: Date = .distantPast
    let powerAssertion = PowerAssertionManager()
    private let metricsTracker = ResourceMetricsTracker()
    private let metricsQueue = DispatchQueue(label: "dev.bistre.invoke.metrics", qos: .utility)
    private var isSamplingMetrics = false
    private var aboutWindowController: AboutWindowController?

    override init() {
        let cfg = ConfigStore.shared
        self.logBuffer = LogRingBuffer(logFilePath: cfg.logFilePath)
        self.processManager = BackendProcessManager(logBuffer: logBuffer)
        self.invokeUpdater = InvokeUpdater(logBuffer: logBuffer)
        self.healthMonitor = HealthMonitor()
        self.systemEvents = SystemEventMonitor()
        self.mainWindowController = MainWebWindowController()
        self.statusBarController = StatusBarController()
        self.installFlow = InvokeInstallFlow(
            logBuffer: logBuffer,
            invokeUpdater: invokeUpdater,
            mainWindowController: mainWindowController
        )
        self.updateScheduler = UpdateScheduler(invokeUpdater: invokeUpdater)

        super.init()
        wireCallbacks()
    }

    deinit {
        if let id = logSubscriptionId {
            logBuffer.unsubscribe(id)
        }
    }

    // MARK: - Lifecycle Entry
    func bootstrap() {
        installMainMenu()
        systemEvents.setGlobalHotkeyEnabled(ConfigStore.shared.globalHotkeyEnabled)
        syncUIWithState()

        startService()
        mainWindowController.showAndFocus()
        updateScheduler.start()
    }

    func handleDockReopen() {
        switch state {
        case .idle, .crashed, .portConflict:
            startService()
        default:
            break
        }
        mainWindowController.showAndFocus()
    }

    func shutdown() {
        mainWindowController.persistWindowState()
        console?.persistWindowState()
        updateScheduler.stop()
        healthMonitor.stop()
        powerAssertion.release()
        systemEvents.setGlobalHotkeyEnabled(false)
    }

    @objc func toggleService() {
        if state.isActive {
            stopService()
        } else {
            startService()
        }
    }

    func promptGentleRestartAfterSettingsChange() {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = L10n.t("配置已保存，需要重启 InvokeAI 生效", "Restart InvokeAI to Apply Changes")
        if case .busy(let inProgress, let pending) = queueState {
            alert.informativeText = L10n.t(
                "检测到当前有 \(inProgress) 个进行中、\(pending) 个排队中的生成任务。立即重启会中断这些任务，你也可以稍后通过菜单栏手动重启 InvokeAI。",
                "There are \(inProgress) active and \(pending) queued jobs. Restarting now will interrupt them; you can also restart InvokeAI later from the menu bar."
            )
            alert.addButton(withTitle: L10n.t("稍后手动重启", "Restart Later"))
            alert.addButton(withTitle: L10n.t("仍立即重启 InvokeAI", "Restart InvokeAI Now"))
            if alert.runModal() == .alertSecondButtonReturn {
                restartService()
            }
        } else {
            alert.informativeText = L10n.t(
                "你修改了引擎、网络或 invokeai.yaml 参数，重启 InvokeAI 后即可生效。",
                "You modified engine, network, or invokeai.yaml settings. Restart InvokeAI for the changes to take effect."
            )
            alert.addButton(withTitle: L10n.t("立即重启 InvokeAI", "Restart InvokeAI Now"))
            alert.addButton(withTitle: L10n.t("稍后手动重启", "Restart Later"))
            if alert.runModal() == .alertFirstButtonReturn {
                restartService()
            }
        }
    }

    func handleQueueStatus(_ status: QueueBusyStatus) {
        if status.isBusy {
            lastBusyReading = Date()
            if baselineCompletedCount == nil {
                baselineCompletedCount = status.completed
            }
            queueState = .busy(inProgress: status.inProgress, pending: status.pending)
        } else if baselineCompletedCount != nil {
            let delta = QueueReading.completionDelta(from: baselineCompletedCount, to: status.completed)
            baselineCompletedCount = nil
            if delta > 0 && !mainWindowController.isFrontmostVisible {
                queueState = .completedUnread(count: delta)
                // Silent Dock badge only — strictly never calls requestUserAttention (no bounce)
                NSApp.dockTile.badgeLabel = "\(delta)"
            } else {
                queueState = .idle
            }
        } else if case .unknown = queueState {
            queueState = .idle
        }
    }

    func clearUnreadCompletion() {
        if case .completedUnread = queueState {
            queueState = .idle
        }
        if NSApp.dockTile.badgeLabel != nil {
            NSApp.dockTile.badgeLabel = nil
        }
    }

    private func resetQueueActivity() {
        baselineCompletedCount = nil
        workbenchQueue = nil
        if queueState != .idle {
            queueState = .idle
        }
        if NSApp.dockTile.badgeLabel != nil {
            NSApp.dockTile.badgeLabel = nil
        }
    }

    func openPendingUpdate(target: UpdateTarget?) {
        if target == nil, let b = updateScheduler.pendingBistre, let inv = updateScheduler.pendingInvoke {
            installFlow.presentCombinedUpdateAlert(bistre: b, invoke: inv)
            return
        }

        switch target {
        case .bistre:
            if let update = updateScheduler.pendingBistre {
                installFlow.presentBistreUpdateAlert(
                    currentVersion: update.currentVersion ?? AboutWindowController.appVersionString,
                    latestVersion: update.latestVersion,
                    releaseURL: update.releaseURL
                )
            } else {
                checkForUpdates()
            }
        case .invokeAI:
            if let update = updateScheduler.pendingInvoke {
                installFlow.presentInvokeUpdateAlert(
                    currentVersion: update.currentVersion,
                    latestVersion: update.latestVersion,
                    sourceLabel: update.sourceLabel,
                    releaseNotesURL: update.releaseURL
                )
            } else {
                checkInvokeAIUpdates()
            }
        case nil:
            checkForUpdates()
        }
    }

    func applyOnboardingLanguage(_ raw: String) {
        guard let lang = AppLanguage(rawValue: raw) else { return }
        ConfigStore.shared.appLanguage = lang
        rebuildMenusAndLocalization()
        syncUIWithState()
        mainWindowController.showOnboardingPage(currentPath: ConfigStore.shared.invokeRoot)
    }

    private func installMainMenu() {
        let built = MenuBuilder.buildMainMenu(
            target: self,
            currentZoomPercent: mainWindowController.currentZoomPercent
        )
        actualSizeMenuItem = built.actualSizeItem
        NSApp.mainMenu = built.menu
    }

    func rebuildMenusAndLocalization() {
        installMainMenu()
        statusBarController.rebuildMenu()
        console?.refreshLocalization()
        preferences?.refreshLocalization()
        aboutWindowController?.refreshLocalization()
    }

    func syncUIWithState() {
        statusBarController.updateState(
            service: state,
            queue: queueState,
            stepProgress: telemetryTracker.currentStepProgress
        )
        preferences?.updateRunningPort(state.isActive ? runtime?.port : nil)
        if console?.isPanelVisible == true { console?.updateState(state) }
        refreshResourceMetrics(force: false)
        switch state {
        case .running(_, let v), .externalAttached(let v):
            mainWindowController.window?.title = v.map { "Bistre · InvokeAI v\($0)" } ?? "Bistre"
        case .starting:
            mainWindowController.window?.title = L10n.t("Bistre — 正在启动…", "Bistre — Starting…")
        case .stopping:
            mainWindowController.window?.title = L10n.t("Bistre — 正在停止…", "Bistre — Stopping…")
        case .idle:
            mainWindowController.window?.title = L10n.t("Bistre — 已停止", "Bistre — Stopped")
        case .portConflict(let p):
            mainWindowController.window?.title = L10n.t("Bistre — 端口 \(p) 冲突", "Bistre — Port \(p) Conflict")
        case .crashed:
            mainWindowController.window?.title = L10n.t("Bistre — 服务异常", "Bistre — Error")
        }
    }

    func syncPowerAssertion() {
        let shouldHold: Bool
        if ConfigStore.shared.preventSleepWhileBusy, baselineCompletedCount != nil,
           Date().timeIntervalSince(lastBusyReading) < 30 {
            shouldHold = true
        } else {
            shouldHold = false
        }
        let wasActive = powerAssertion.isActive
        powerAssertion.setActive(shouldHold)
        if powerAssertion.isActive != wasActive {
            if powerAssertion.isActive {
                logBuffer.appendSystem("检测到生图任务进行中，已自动开启防休眠保护。")
            } else {
                logBuffer.appendSystem("已释放防休眠保护。")
            }
        }
    }

    private func syncHealthPollingCadence() {
        let interval: TimeInterval
        switch state {
        case .starting, .stopping:
            interval = 1.5
        case .running, .externalAttached:
            if case .busy = queueState {
                interval = 1.8
            } else {
                interval = 4.5
            }
        case .idle, .crashed, .portConflict:
            interval = 5.0
        }
        healthMonitor.setInterval(interval)
    }

    /// Samples memory, Swap & LAN metrics on demand (menu open, console visible,
    /// or low-frequency every 10s while generation queue is busy for proactive Swap alerts)
    /// on a dedicated background utility queue so the main thread is never blocked.
    func refreshResourceMetrics(force: Bool = false) {
        let isBusy: Bool
        if case .busy = queueState { isBusy = true } else { isBusy = false }
        let shouldCheckBusySwap = isBusy && mainWindowController.isMainWindowVisible && Date().timeIntervalSince(lastBusySwapCheckAt) >= 10.0
        guard force || console?.isPanelVisible == true || shouldCheckBusySwap else { return }
        guard !isSamplingMetrics else { return }
        isSamplingMetrics = true
        if shouldCheckBusySwap {
            lastBusySwapCheckAt = Date()
        }

        let sampleDetails = force || console?.isPanelVisible == true
        let managedPID = processManager.managedPID
        let isExternalHealthy: Bool
        if case .externalAttached = state {
            isExternalHealthy = true
        } else {
            isExternalHealthy = false
        }
        let isHealthy = state.isHealthy
        let port = active.port
        let sessionID = runtime?.id
        let allowLAN = active.allowLAN
        let caffeinateActive = powerAssertion.isActive

        metricsQueue.async { [weak self, telemetryTracker] in
            guard let self = self else { return }
            if !sampleDetails {
                let swap = ResourceMetrics.systemSwapUsageBytes().used
                let pressure = ResourceMetrics.systemMemoryPressure()
                DispatchQueue.main.async {
                    self.isSamplingMetrics = false
                    guard self.runtime?.id == sessionID, case .busy = self.queueState,
                          self.mainWindowController.isMainWindowVisible else { return }
                    if let warning = telemetryTracker.checkSwapWarning(
                        swapUsedBytes: swap, isQueueBusy: true, pressure: pressure
                    ) { self.presentPerformanceWarning(warning) }
                }
                return
            }
            let snapshot = self.metricsTracker.sample(
                managedPID: managedPID,
                isExternalHealthy: isExternalHealthy,
                port: port,
                caffeinateActive: caffeinateActive
            )
            let lanURL: String?
            if allowLAN, isHealthy, let ip = NetworkDiagnostics.localLANIPAddress() {
                lanURL = "http://\(ip):\(port)"
            } else {
                lanURL = nil
            }
            let models = telemetryTracker.topResidentModels
            let swapWarn = telemetryTracker.checkSwapWarning(
                swapUsedBytes: snapshot.swapUsedBytes,
                isQueueBusy: isBusy,
                pressure: snapshot.pressure
            )
            DispatchQueue.main.async {
                self.isSamplingMetrics = false
                guard self.runtime?.id == sessionID else { return }
                self.statusBarController.updateMetrics(snapshot: snapshot, lanURL: lanURL, residentModels: models)
                if self.console?.isPanelVisible == true { self.console?.updateMemorySummary(snapshot.consoleSummary) }
                if let warn = swapWarn {
                    self.presentPerformanceWarning(warn)
                }
            }
        }
    }

    func presentPerformanceWarning(_ warning: PerformanceWarning) {
        mainWindowController.toasts.warn(
            warning,
            config: { [weak self] in
                self?.presentPreferences(tab: .engineConfig)
            },
            logs: { [weak self] in
                self?.showConsoleWindow()
            }
        )
    }

    var currentRunningInvokeVersion: String? {
        guard runtime?.root == ConfigStore.shared.invokeRoot else { return nil }
        switch state {
        case .running(_, let v):
            return v
        default:
            return nil
        }
    }

    // MARK: - Window & Utility Actions
    @objc func showMainWindow() {
        clearUnreadCompletion()
        mainWindowController.showAndFocus()
    }
    @objc func openInDefaultBrowser() { NSWorkspace.shared.open(active.baseURL) }
    @objc func showConsoleWindow() {
        if console == nil { console = makeConsole() }
        console?.showAndFocus()
    }
    @objc func showPreferences() { presentPreferences(tab: nil) }
    func presentPreferences(tab: PreferencesTab?) {
        if preferences == nil { preferences = makePreferences() }
        preferences?.updateRunningPort(state.isActive ? runtime?.port : nil)
        preferences?.showAndFocus(tab: tab)
    }
    @objc func openTerminal() { TerminalLauncher.openInteractiveTerminal(session: active) }
    @objc func openRootDirectory() { NSWorkspace.shared.open(URL(fileURLWithPath: active.root)) }
    @objc func checkForUpdates() { installFlow.checkBistreUpdates() }
    @objc func checkInvokeAIUpdates() {
        installFlow.checkInvokeAIUpdates(runningVersion: currentRunningInvokeVersion)
    }
    @objc func reloadWebView() { mainWindowController.reload() }
    @objc func hardReloadWebView() { mainWindowController.hardReload() }
    @objc func zoomIn() { mainWindowController.zoomIn() }
    @objc func zoomOut() { mainWindowController.zoomOut() }
    @objc func resetZoom() { mainWindowController.resetZoom() }

    @objc func showAbout() {
        if aboutWindowController == nil {
            let ctrl = AboutWindowController()
            ctrl.onCheckUpdates = { [weak self] done in
                self?.installFlow.checkBistreUpdates(completion: done)
            }
            aboutWindowController = ctrl
        }
        aboutWindowController?.show(serviceState: state, serverURL: active.baseURL.absoluteString)
    }
}
