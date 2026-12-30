import BistreCore
import Cocoa

final class AppCoordinator: NSObject {
    let logBuffer: LogRingBuffer
    let processManager: BackendProcessManager
    let invokeUpdater: InvokeUpdater
    let healthMonitor: HealthMonitor
    let systemEvents: SystemEventMonitor
    let mainWindowController: MainWebWindowController
    let consoleWindowController: ConsoleWindowController
    let preferencesWindowController: PreferencesWindowController
    let statusBarController: StatusBarController
    let installFlow: InvokeInstallFlow
    let updateScheduler: UpdateScheduler

    private var state: ServiceState = .idle {
        didSet {
            if state != oldValue {
                if !state.isHealthy {
                    resetQueueActivity()
                    telemetryTracker.resetAll()
                    mainWindowController.dismissPerformanceWarningToast(animated: false)
                    metricsQueue.async { [weak self] in
                        self?.metricsTracker.reset()
                    }
                }
                syncHealthPollingCadence()
                syncUIWithState()
            }
        }
    }

    private var queueState: QueueActivityState = .idle {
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

    private var baselineCompletedCount: Int?
    private var logSubscriptionId: UUID?
    private var shouldStopExternalOnQuit = false
    private weak var actualSizeMenuItem: NSMenuItem?
    private let telemetryTracker = RuntimeTelemetryTracker()
    private var lastBusySwapCheckAt: Date = .distantPast
    private let powerAssertion = PowerAssertionManager()
    private let metricsTracker = ResourceMetricsTracker()
    private let metricsQueue = DispatchQueue(label: "dev.bistre.app.metrics", qos: .utility)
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
        self.consoleWindowController = ConsoleWindowController(logBuffer: logBuffer)
        self.preferencesWindowController = PreferencesWindowController()
        self.statusBarController = StatusBarController()
        self.installFlow = InvokeInstallFlow(
            logBuffer: logBuffer,
            processManager: processManager,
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

    // MARK: - Wiring
    private func wireCallbacks() {
        installFlow.onStartService = { [weak self] in self?.startService() }
        installFlow.onShowConsole = { [weak self] in self?.showConsoleWindow() }
        installFlow.onShowPreferences = { [weak self] in self?.showPreferences() }
        installFlow.onUpdateState = { [weak self] newState in self?.state = newState }
        installFlow.onClearPendingUpdate = { [weak self] target in
            self?.updateScheduler.clearPending(target: target)
        }

        updateScheduler.runningInvokeVersionProvider = { [weak self] in
            switch self?.state {
            case .running(_, let v), .externalAttached(let v): return v
            default: return nil
            }
        }
        updateScheduler.isMainWindowVisibleProvider = { [weak self] in
            self?.mainWindowController.isMainWindowVisible ?? false
        }
        updateScheduler.onPendingUpdatesChanged = { [weak self] bistre, invoke in
            self?.statusBarController.updatePendingUpdates(bistre: bistre, invoke: invoke)
        }
        updateScheduler.onShowToast = { [weak self] title, subtitle, target in
            self?.mainWindowController.showUpdateToast(
                title: title,
                subtitle: subtitle,
                actionTitle: L10n.t("查看", "View"),
                onAction: { [weak self] in
                    self?.openPendingUpdate(target: target)
                },
                onDismiss: { [weak self] in
                    self?.updateScheduler.markToastDismissed()
                }
            )
        }
        updateScheduler.onDismissToast = { [weak self] in
            self?.mainWindowController.dismissUpdateToast(animated: true)
        }

        processManager.onUnexpectedExit = { [weak self] code in
            guard let self = self else { return }
            self.state = .crashed(exitCode: code)
            let tail = self.logBuffer.tailLines(6).joined(separator: "\n")
            self.mainWindowController.showErrorPage(
                title: L10n.t("InvokeAI 后端服务异常退出 (Code \(code))", "InvokeAI Backend Exited Unexpectedly (Code \(code))"),
                detail: tail.isEmpty ? L10n.t("请打开实时日志查看详细错误信息。", "Open Live Logs for detailed error output.") : tail,
                showPreferencesButton: true
            )
        }

        processManager.onProcessStopped = { [weak self] in
            self?.state = .idle
        }

        healthMonitor.onProbeResult = { [weak self] result in
            self?.handleHealthProbe(result)
        }

        healthMonitor.onQueueStatus = { [weak self] status in
            self?.handleQueueStatus(status)
        }

        systemEvents.onSystemWake = { [weak self] in
            self?.handleSystemWake()
        }

        systemEvents.onGlobalHotkey = { [weak self] in
            self?.mainWindowController.toggleVisibility()
        }

        mainWindowController.onWindowDidBecomeKey = { [weak self] in
            self?.clearUnreadCompletion()
            self?.updateScheduler.presentPendingToastIfNeeded()
        }
        mainWindowController.onZoomChanged = { [weak self] percent in
            self?.actualSizeMenuItem?.title = MenuBuilder.actualSizeTitle(percent: percent)
        }

        mainWindowController.bridge.onRequestRestart = { [weak self] in self?.restartService() }
        mainWindowController.bridge.onRequestOpenConsole = { [weak self] in self?.showConsoleWindow() }
        mainWindowController.bridge.onRequestOpenPreferences = { [weak self] in self?.showPreferences() }
        mainWindowController.bridge.onRequestPickRootDir = { [weak self] in self?.installFlow.pickRootDirectoryAndStart() }
        mainWindowController.bridge.onRequestSetMirrors = { [weak self] pypi, hf in
            self?.installFlow.applyOnboardingMirrors(pypiRaw: pypi, hfRaw: hf)
        }
        mainWindowController.bridge.onRequestSetLanguage = { [weak self] langRaw in
            self?.applyOnboardingLanguage(langRaw)
        }
        mainWindowController.bridge.onRequestInstallInvokeAI = { [weak self] pypi, hf in
            self?.installFlow.applyOnboardingMirrors(pypiRaw: pypi, hfRaw: hf)
            self?.installFlow.pickDirectoryAndInstallInvokeAI()
        }
        mainWindowController.bridge.onRequestCancelInstall = { [weak self] in
            self?.invokeUpdater.cancelCurrentTask()
        }
        mainWindowController.bridge.onRequestResumeInstall = { [weak self] in
            self?.installFlow.resumePendingInstall()
        }

        consoleWindowController.onOpenMainWindow = { [weak self] in self?.showMainWindow() }
        consoleWindowController.onOpenTerminal = { TerminalLauncher.openInteractiveTerminal() }
        consoleWindowController.onToggleService = { [weak self] in self?.toggleService() }
        consoleWindowController.onRestartService = { [weak self] in self?.restartService() }
        consoleWindowController.onCopyDiagnostics = { [weak self] in self?.copyDiagnosticsReport() }

        statusBarController.onMenuWillOpen = { [weak self] in self?.refreshResourceMetrics(force: true) }
        statusBarController.onOpenMainWindow = { [weak self] in self?.showMainWindow() }
        statusBarController.onOpenInBrowser = { [weak self] in self?.openInDefaultBrowser() }
        statusBarController.onOpenConsole = { [weak self] in self?.showConsoleWindow() }
        statusBarController.onOpenTerminal = { TerminalLauncher.openInteractiveTerminal() }
        statusBarController.onToggleService = { [weak self] in self?.toggleService() }
        statusBarController.onRestartService = { [weak self] in self?.restartService() }
        statusBarController.onOpenRootDir = { [weak self] in self?.openRootDirectory() }
        statusBarController.onOpenOutputsDir = { [weak self] in self?.openOutputsDirectory() }
        statusBarController.onCopyLatestOutput = { [weak self] in self?.copyLatestOutput() }
        statusBarController.onCopyLANURL = { [weak self] in self?.copyLANURL() }
        statusBarController.onOpenPreferences = { [weak self] in self?.showPreferences() }
        statusBarController.onCheckInvokeUpdates = { [weak self] in self?.checkInvokeAIUpdates() }
        statusBarController.onCheckUpdates = { [weak self] in self?.checkForUpdates() }
        statusBarController.onOpenPendingUpdate = { [weak self] target in self?.openPendingUpdate(target: target) }
        statusBarController.onShowAbout = { [weak self] in self?.showAbout() }
        statusBarController.onQuit = { NSApp.terminate(nil) }

        preferencesWindowController.onShowAbout = { [weak self] in
            self?.showAbout()
        }
        preferencesWindowController.onHardReloadWebUI = { [weak self] in
            self?.mainWindowController.hardReload()
        }
        preferencesWindowController.isBackendActiveProvider = { [weak self] in
            self?.state.isActive ?? false
        }

        preferencesWindowController.onSettingsChanged = { [weak self] needsRestart in
            guard let self = self else { return }
            let cfg = ConfigStore.shared
            self.mainWindowController.setWebInspectorEnabled(cfg.webInspectorEnabled)
            self.mainWindowController.applyTitlebarStyle()
            self.systemEvents.setGlobalHotkeyEnabled(cfg.globalHotkeyEnabled)
            self.logBuffer.updateLogFilePath(cfg.logFilePath)
            self.syncPowerAssertion()
            self.updateScheduler.handleSettingsChanged()
            self.rebuildMenusAndLocalization()
            self.syncUIWithState()
            if needsRestart && self.state.isActive {
                self.promptGentleRestartAfterSettingsChange()
            }
        }

        logSubscriptionId = logBuffer.subscribe { [weak self] chunk in
            guard let self = self else { return }
            let isInstalling = self.invokeUpdater.isUpdating
            if self.state.isHealthy && !isInstalling {
                let ingested = self.telemetryTracker.ingest(chunk: chunk)
                if let warn = ingested.newWarning {
                    self.presentPerformanceWarning(warn)
                }
                if let step = ingested.stepProgress {
                    self.statusBarController.updateState(
                        service: self.state,
                        queue: self.queueState,
                        stepProgress: step
                    )
                }
                return
            }
            guard self.state == .starting || isInstalling else { return }
            let lines = chunk
                .components(separatedBy: .newlines)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            guard let lastLine = lines.last else { return }
            let joined = lines.joined(separator: "\n")
            let (percent, stageText) = isInstalling
                ? InvokeUpdater.classifyProgress(for: joined)
                : BackendProcessManager.classifyStartupProgress(for: joined)
            self.mainWindowController.updateStartingProgress(
                percent: percent,
                stageText: stageText,
                rawLog: String(lastLine.prefix(110))
            )
        }
    }

    // MARK: - Lifecycle Entry
    func bootstrap() {
        installMainMenu()
        systemEvents.setGlobalHotkeyEnabled(ConfigStore.shared.globalHotkeyEnabled)
        syncUIWithState()

        mainWindowController.showStartingPage(
            status: L10n.t("正在检测本地 InvokeAI 服务…", "Checking local InvokeAI service…")
        )
        mainWindowController.showAndFocus()

        healthMonitor.probeOnce { [weak self] result in
            guard let self = self else { return }
            DispatchQueue.main.async {
                if result.isHealthy {
                    self.state = .externalAttached(version: result.version)
                    self.logBuffer.appendSystem("检测到已有外部 InvokeAI 服务在 \(ConfigStore.shared.baseURLString) 运行，已直接连接。")
                    self.mainWindowController.loadInvokeAppIfNeeded(force: true)
                } else {
                    self.startService()
                }
                self.healthMonitor.start(interval: 1.5)
                self.updateScheduler.start()
            }
        }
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

    private func handleSystemWake() {
        logBuffer.appendSystem("系统已从休眠唤醒，正在自检 InvokeAI 服务状态…")
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            guard let self = self else { return }
            self.healthMonitor.probeOnce { result in
                DispatchQueue.main.async {
                    if result.isHealthy {
                        if !self.state.isHealthy {
                            self.handleHealthProbe(result)
                            self.mainWindowController.reload()
                        }
                    } else if self.processManager.isManagedProcessRunning == false && self.state.isHealthy {
                        self.logBuffer.appendSystem("唤醒自检发现后端未响应，状态已更新。")
                        self.state = .idle
                    }
                }
            }
        }
    }

    func buildDockMenu() -> NSMenu {
        MenuBuilder.buildDockMenu(state: state, queue: queueState, target: self)
    }

    func confirmTerminationIfNeeded() -> NSApplication.TerminateReply {
        shouldStopExternalOnQuit = false

        if ConfigStore.shared.smartQuitProtection && state.isHealthy {
            if let queue = healthMonitor.fetchQueueBusyStatusSync(timeout: 1.0), queue.isBusy {
                let alert = NSAlert()
                alert.messageText = L10n.t("InvokeAI 仍有未完成的任务", "Active InvokeAI Jobs Running")
                alert.informativeText = L10n.t(
                    "当前有 \(queue.inProgress) 个进行中、\(queue.pending) 个排队中的生成任务。退出应用将停止 InvokeAI 并中断当前任务，确定要继续退出吗？",
                    "There are \(queue.inProgress) in-progress and \(queue.pending) pending jobs. Quitting will stop InvokeAI and interrupt them. Continue?"
                )
                alert.addButton(withTitle: L10n.t("仍然退出", "Quit Anyway"))
                alert.addButton(withTitle: L10n.t("取消", "Cancel"))
                if alert.runModal() != .alertFirstButtonReturn {
                    return .terminateCancel
                }
            }
        }

        if case .externalAttached = state {
            let alert = NSAlert()
            alert.messageText = L10n.t("检测到外部启动的 InvokeAI 服务", "External InvokeAI Server Detected")
            alert.informativeText = L10n.t(
                "当前连接的后端并非由 Bistre 启动。退出桌面端时，是否一并停止该外部进程？",
                "The connected backend was not started by Bistre. Would you like to stop it as well?"
            )
            alert.addButton(withTitle: L10n.t("仅退出 Bistre（保留外部服务）", "Quit Bistre Only (Keep Server)"))
            alert.addButton(withTitle: L10n.t("退出并停止外部服务", "Quit & Stop Server"))
            alert.addButton(withTitle: L10n.t("取消", "Cancel"))
            let resp = alert.runModal()
            if resp == .alertThirdButtonReturn {
                return .terminateCancel
            }
            shouldStopExternalOnQuit = (resp == .alertSecondButtonReturn)
        }

        return .terminateNow
    }

    func shutdown() {
        mainWindowController.persistWindowState()
        consoleWindowController.persistWindowState()
        updateScheduler.stop()
        healthMonitor.stop()
        powerAssertion.release()
        systemEvents.setGlobalHotkeyEnabled(false)
        state = .stopping
        processManager.stopSync(includeExternal: shouldStopExternalOnQuit, timeoutSeconds: 5.0)
    }

    // MARK: - Service Operations
    @objc func startService() {
        guard !processManager.isManagedProcessRunning else { return }

        let cfg = ConfigStore.shared

        if !FileManager.default.isExecutableFile(atPath: cfg.invokeBinPath) {
            state = .idle
            logBuffer.appendSystem("未在 \(cfg.invokeRoot) 检测到 InvokeAI，已展示首次配置引导页。")
            mainWindowController.showOnboardingPage(currentPath: cfg.invokeRoot)
            return
        }

        if healthMonitor.isPortListening(host: cfg.host, port: cfg.port) {
            healthMonitor.probeOnce { [weak self] result in
                guard let self = self else { return }
                DispatchQueue.main.async {
                    if result.isHealthy {
                        self.state = .externalAttached(version: result.version)
                        self.logBuffer.appendSystem("端口 \(cfg.port) 已有 InvokeAI 服务在运行，已自动连接。")
                        self.mainWindowController.loadInvokeAppIfNeeded(force: true)
                    } else {
                        self.state = .portConflict(port: cfg.port)
                        DispatchQueue.global(qos: .userInitiated).async {
                            let occupant = NetworkDiagnostics.describePortOccupant(port: cfg.port)
                            DispatchQueue.main.async {
                                let occupantLine = occupant.map {
                                    L10n.t("占用进程：\($0)\n", "Occupied by: \($0)\n")
                                } ?? ""
                                self.logBuffer.appendSystem("启动中止：端口 \(cfg.port) 已被其他非 InvokeAI 程序占用\(occupant.map { " (\($0))" } ?? "")。")
                                self.mainWindowController.showErrorPage(
                                    title: L10n.t("端口 \(cfg.port) 已被占用", "Port \(cfg.port) Is In Use"),
                                    detail: L10n.t(
                                        "\(occupantLine)检测到本地 \(cfg.host):\(cfg.port) 已被其他程序监听，因此无法启动 InvokeAI。\n请关闭占用该端口的程序，或点击下方「打开偏好设置」更换服务端口。",
                                        "\(occupantLine)\(cfg.host):\(cfg.port) is already in use by another process.\nClose the conflicting process or open Settings to change the port."
                                    ),
                                    showPreferencesButton: true
                                )
                            }
                        }
                    }
                }
            }
            return
        }

        MultiuserPromptFlow.promptIfNeededBeforeStart(
            invokeRoot: cfg.invokeRoot,
            allowLANAccess: cfg.allowLANAccess
        )

        state = .starting
        mainWindowController.showStartingPage(
            status: L10n.t("正在启动 invokeai-web…", "Starting invokeai-web…")
        )
        do {
            try processManager.start()
        } catch {
            state = .crashed(exitCode: -1)
            mainWindowController.showErrorPage(
                title: L10n.t("无法启动 InvokeAI 后端", "Failed to Start InvokeAI Backend"),
                detail: error.localizedDescription,
                showPreferencesButton: true
            )
        }
    }

    @objc func stopService() {
        state = .stopping
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            self?.processManager.stopSync(includeExternal: true, timeoutSeconds: 5.0)
            DispatchQueue.main.async {
                self?.state = .idle
                self?.mainWindowController.showErrorPage(
                    title: L10n.t("InvokeAI 已停止", "InvokeAI Stopped"),
                    detail: L10n.t(
                        "后端进程已安全释放内存。点击下方「重启服务」可随时恢复运行。",
                        "Backend memory has been released safely. Click Restart below to resume anytime."
                    )
                )
            }
        }
    }

    @objc func toggleService() {
        if state.isActive {
            stopService()
        } else {
            startService()
        }
    }

    private func promptGentleRestartAfterSettingsChange() {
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

    @objc func restartService() {
        state = .stopping
        mainWindowController.showStartingPage(
            status: L10n.t("正在重启 InvokeAI…", "Restarting InvokeAI…")
        )
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            self?.processManager.stopSync(includeExternal: true, timeoutSeconds: 5.0)
            Thread.sleep(forTimeInterval: 0.6)
            DispatchQueue.main.async {
                self?.startService()
            }
        }
    }

    // MARK: - Health, Queue & UI Sync
    private func handleHealthProbe(_ result: HealthProbeResult) {
        if result.isHealthy {
            if let pid = processManager.managedPID {
                let target: ServiceState = .running(pid: pid, version: result.version)
                if state != target {
                    state = target
                    logBuffer.appendSystem("API 健康检查通过 (\(ConfigStore.shared.baseURLString))")
                    mainWindowController.loadInvokeAppIfNeeded()
                }
            } else if state != .stopping {
                let target: ServiceState = .externalAttached(version: result.version)
                if state != target {
                    state = target
                    mainWindowController.loadInvokeAppIfNeeded()
                }
            }
        } else {
            if processManager.isManagedProcessRunning {
                if state != .starting && state != .stopping {
                    state = .starting
                }
            } else if case .externalAttached = state {
                state = .idle
            }
        }
        refreshResourceMetrics(force: false)
    }

    private func handleQueueStatus(_ status: QueueBusyStatus) {
        if status.isBusy {
            if case .busy = queueState {
                // Already tracking this batch
            } else {
                baselineCompletedCount = status.completed
            }
            queueState = .busy(inProgress: status.inProgress, pending: status.pending)
        } else if case .busy = queueState {
            let delta = max(1, status.completed - (baselineCompletedCount ?? status.completed))
            baselineCompletedCount = nil
            if !mainWindowController.isFrontmostVisible {
                queueState = .completedUnread(count: delta)
                // Silent Dock badge only — strictly never calls requestUserAttention (no bounce)
                NSApp.dockTile.badgeLabel = "\(delta)"
            } else {
                queueState = .idle
            }
        }
    }

    private func clearUnreadCompletion() {
        if case .completedUnread = queueState {
            queueState = .idle
        }
        if NSApp.dockTile.badgeLabel != nil {
            NSApp.dockTile.badgeLabel = nil
        }
    }

    private func resetQueueActivity() {
        baselineCompletedCount = nil
        if queueState != .idle {
            queueState = .idle
        }
        if NSApp.dockTile.badgeLabel != nil {
            NSApp.dockTile.badgeLabel = nil
        }
    }

    private func openPendingUpdate(target: UpdateTarget?) {
        if target == nil, let b = updateScheduler.pendingBistre, let inv = updateScheduler.pendingInvoke {
            installFlow.presentCombinedUpdateAlert(bistre: b, invoke: inv, queueState: queueState)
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
                    releaseNotesURL: update.releaseURL,
                    queueState: queueState
                )
            } else {
                checkInvokeAIUpdates()
            }
        case nil:
            checkForUpdates()
        }
    }

    private func applyOnboardingLanguage(_ raw: String) {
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

    private func rebuildMenusAndLocalization() {
        installMainMenu()
        statusBarController.rebuildMenu()
        consoleWindowController.refreshLocalization()
        preferencesWindowController.refreshLocalization()
        aboutWindowController?.refreshLocalization()
    }

    private func syncUIWithState() {
        statusBarController.updateState(
            service: state,
            queue: queueState,
            stepProgress: telemetryTracker.currentStepProgress
        )
        consoleWindowController.updateState(state)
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

    private func syncPowerAssertion() {
        let shouldHold: Bool
        if ConfigStore.shared.preventSleepWhileBusy, case .busy = queueState {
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
                logBuffer.appendSystem("生图队列已空闲，已释放防休眠保护。")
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
    private func refreshResourceMetrics(force: Bool = false) {
        let isBusy: Bool
        if case .busy = queueState { isBusy = true } else { isBusy = false }
        let shouldCheckBusySwap = isBusy && Date().timeIntervalSince(lastBusySwapCheckAt) >= 10.0
        guard force || consoleWindowController.isPanelVisible || shouldCheckBusySwap else { return }
        guard !isSamplingMetrics else { return }
        isSamplingMetrics = true
        if shouldCheckBusySwap {
            lastBusySwapCheckAt = Date()
        }

        let managedPID = processManager.managedPID
        let isExternalHealthy: Bool
        if case .externalAttached = state {
            isExternalHealthy = true
        } else {
            isExternalHealthy = false
        }
        let isHealthy = state.isHealthy
        let port = ConfigStore.shared.port
        let allowLAN = ConfigStore.shared.allowLANAccess
        let caffeinateActive = powerAssertion.isActive

        metricsQueue.async { [weak self] in
            guard let self = self else { return }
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
            let models = self.telemetryTracker.topResidentModels
            let swapWarn = self.telemetryTracker.checkSwapWarning(
                swapUsedBytes: snapshot.swapUsedBytes,
                isQueueBusy: isBusy,
                pressure: snapshot.pressure
            )
            DispatchQueue.main.async {
                self.isSamplingMetrics = false
                self.statusBarController.updateMetrics(snapshot: snapshot, lanURL: lanURL, residentModels: models)
                self.consoleWindowController.updateMemorySummary(snapshot.consoleSummary)
                if let warn = swapWarn {
                    self.presentPerformanceWarning(warn)
                }
            }
        }
    }

    private func presentPerformanceWarning(_ warning: PerformanceWarning) {
        mainWindowController.showPerformanceWarningToast(
            warning: warning,
            onOpenConfig: { [weak self] in
                self?.preferencesWindowController.showAndFocus(tab: .engineConfig)
            },
            onOpenLogs: { [weak self] in
                self?.showConsoleWindow()
            }
        )
    }

    private var currentRunningInvokeVersion: String? {
        switch state {
        case .running(_, let v), .externalAttached(let v):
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
    @objc func openInDefaultBrowser() { NSWorkspace.shared.open(ConfigStore.shared.baseURL) }
    @objc func showConsoleWindow() {
        consoleWindowController.showAndFocus()
        refreshResourceMetrics(force: true)
    }
    @objc func showPreferences() { preferencesWindowController.showAndFocus() }
    @objc func openTerminal() { TerminalLauncher.openInteractiveTerminal() }
    @objc func openRootDirectory() { NSWorkspace.shared.open(URL(fileURLWithPath: ConfigStore.shared.invokeRoot)) }
    @objc func openOutputsDirectory() { NSWorkspace.shared.open(URL(fileURLWithPath: ConfigStore.shared.outputsDirPath)) }
    @objc func checkForUpdates() { installFlow.checkBistreUpdates() }
    @objc func checkInvokeAIUpdates() {
        installFlow.checkInvokeAIUpdates(runningVersion: currentRunningInvokeVersion, queueState: queueState)
    }
    @objc func reloadWebView() { mainWindowController.reload() }
    @objc func hardReloadWebView() { mainWindowController.hardReload() }
    @objc func zoomIn() { mainWindowController.zoomIn() }
    @objc func zoomOut() { mainWindowController.zoomOut() }
    @objc func resetZoom() { mainWindowController.resetZoom() }

    @objc func copyLatestOutput() {
        guard let url = OutputFinder.latestOutputImageURL(in: ConfigStore.shared.outputsDirPath) else {
            NSSound.beep()
            logBuffer.appendSystem("输出目录中未找到可复制的图片。")
            return
        }
        if OutputPasteboard.copyImage(url) {
            logBuffer.appendSystem("已复制最新出图到剪贴板：\(url.lastPathComponent)")
        } else {
            NSSound.beep()
        }
    }

    @objc func revealLatestOutput() {
        guard let url = OutputFinder.latestOutputImageURL(in: ConfigStore.shared.outputsDirPath) else {
            openOutputsDirectory()
            return
        }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    @objc func copyLANURL() {
        guard let ip = NetworkDiagnostics.localLANIPAddress() else {
            NSSound.beep()
            return
        }
        let urlString = "http://\(ip):\(ConfigStore.shared.port)"
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(urlString, forType: .string)
        logBuffer.appendSystem("已复制局域网访问地址：\(urlString)")
    }

    @objc func copyDiagnosticsReport() {
        let report = DiagnosticsReportBuilder.build(
            serviceState: state,
            managedPID: processManager.managedPID,
            caffeinateActive: powerAssertion.isActive,
            logBuffer: logBuffer
        )
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(report, forType: .string)
        logBuffer.appendSystem("已复制诊断报告到剪贴板。")
    }

    @objc func showAbout() {
        if aboutWindowController == nil {
            let ctrl = AboutWindowController()
            ctrl.onCheckUpdates = { [weak self] done in
                self?.installFlow.checkBistreUpdates(completion: done)
            }
            aboutWindowController = ctrl
        }
        aboutWindowController?.show(serviceState: state)
    }
}
