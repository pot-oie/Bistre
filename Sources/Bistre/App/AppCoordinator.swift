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

    private var state: ServiceState = .idle {
        didSet {
            if state != oldValue {
                if !state.isHealthy {
                    resetQueueActivity()
                    metricsTracker.reset()
                }
                syncUIWithState()
            }
        }
    }

    private var queueState: QueueActivityState = .idle {
        didSet {
            if queueState != oldValue {
                syncPowerAssertion()
                syncUIWithState()
            }
        }
    }

    private var baselineCompletedCount: Int?
    private var logSubscriptionId: UUID?
    private var shouldStopExternalOnQuit = false
    private var lastInstallTargetRoot: String?
    private weak var actualSizeMenuItem: NSMenuItem?
    private let powerAssertion = PowerAssertionManager()
    private let metricsTracker = ResourceMetricsTracker()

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
        processManager.onUnexpectedExit = { [weak self] code in
            guard let self = self else { return }
            self.state = .crashed(exitCode: code)
            let tail = self.logBuffer.tailLines(6).joined(separator: "\n")
            self.mainWindowController.showErrorPage(
                title: "InvokeAI 后端服务异常退出 (Code \(code))",
                detail: tail.isEmpty ? "请打开实时日志查看详细错误信息。" : tail,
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
        }
        mainWindowController.onZoomChanged = { [weak self] percent in
            self?.updateActualSizeMenuTitle(percent: percent)
        }

        mainWindowController.bridge.onRequestRestart = { [weak self] in self?.restartService() }
        mainWindowController.bridge.onRequestOpenConsole = { [weak self] in self?.showConsoleWindow() }
        mainWindowController.bridge.onRequestOpenPreferences = { [weak self] in self?.showPreferences() }
        mainWindowController.bridge.onRequestPickRootDir = { [weak self] in self?.pickRootDirectoryAndStart() }
        mainWindowController.bridge.onRequestSetMirrors = { [weak self] pypi, hf in
            self?.applyOnboardingMirrors(pypiRaw: pypi, hfRaw: hf)
        }
        mainWindowController.bridge.onRequestSetLanguage = { [weak self] langRaw in
            self?.applyOnboardingLanguage(langRaw)
        }
        mainWindowController.bridge.onRequestInstallInvokeAI = { [weak self] pypi, hf in
            self?.applyOnboardingMirrors(pypiRaw: pypi, hfRaw: hf)
            self?.pickDirectoryAndInstallInvokeAI()
        }
        mainWindowController.bridge.onRequestCancelInstall = { [weak self] in
            self?.invokeUpdater.cancelCurrentTask()
        }
        mainWindowController.bridge.onRequestResumeInstall = { [weak self] in
            self?.resumePendingInstall()
        }

        consoleWindowController.onOpenMainWindow = { [weak self] in self?.showMainWindow() }
        consoleWindowController.onOpenTerminal = { TerminalLauncher.openInteractiveTerminal() }
        consoleWindowController.onToggleService = { [weak self] in self?.toggleService() }
        consoleWindowController.onRestartService = { [weak self] in self?.restartService() }
        consoleWindowController.onCopyDiagnostics = { [weak self] in self?.copyDiagnosticsReport() }

        statusBarController.onMenuWillOpen = { [weak self] in self?.refreshResourceMetrics() }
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
        statusBarController.onQuit = { NSApp.terminate(nil) }

        preferencesWindowController.onSettingsChanged = { [weak self] needsRestart in
            guard let self = self else { return }
            let cfg = ConfigStore.shared
            self.mainWindowController.setWebInspectorEnabled(cfg.webInspectorEnabled)
            self.mainWindowController.applyTitlebarStyle()
            self.systemEvents.setGlobalHotkeyEnabled(cfg.globalHotkeyEnabled)
            self.logBuffer.updateLogFilePath(cfg.logFilePath)
            self.syncPowerAssertion()
            // Live-reload localization across all menus and windows
            NSApp.mainMenu = self.buildMainMenu()
            self.statusBarController.rebuildMenu()
            self.consoleWindowController.refreshLocalization()
            self.preferencesWindowController.refreshLocalization()
            self.syncUIWithState()
            if needsRestart {
                self.restartService()
            }
        }

        logSubscriptionId = logBuffer.subscribe { [weak self] chunk in
            guard let self = self else { return }
            let isInstalling = self.invokeUpdater.isUpdating
            guard self.state == .starting || isInstalling else { return }
            let lines = chunk
                .components(separatedBy: .newlines)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            guard let lastLine = lines.last else { return }
            let joined = lines.joined(separator: "\n")
            let (percent, stageText) = isInstalling
                ? self.classifyInstallOrUpgradeProgress(for: joined)
                : self.classifyStartupProgress(for: joined)
            self.mainWindowController.updateStartingProgress(
                percent: percent,
                stageText: stageText,
                rawLog: String(lastLine.prefix(110))
            )
        }
    }

    // MARK: - Lifecycle Entry
    func bootstrap() {
        NSApp.mainMenu = buildMainMenu()
        systemEvents.setGlobalHotkeyEnabled(ConfigStore.shared.globalHotkeyEnabled)
        syncUIWithState()

        mainWindowController.showStartingPage(status: "正在检测本地 InvokeAI 服务…")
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
                        // Gentle check: keep canvas intact unless backend recovered from a non-healthy state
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
        let menu = NSMenu()
        let statusItem = NSMenuItem(title: state.statusDescription, action: nil, keyEquivalent: "")
        statusItem.isEnabled = false
        menu.addItem(statusItem)
        menu.addItem(.separator())

        menu.addItem(makeMenuItem(L10n.t("显示主窗口", "Show Main Window"), action: #selector(showMainWindow)))
        menu.addItem(makeMenuItem(L10n.t("实时日志与控制台", "Live Logs & Console"), action: #selector(showConsoleWindow)))
        menu.addItem(makeMenuItem(L10n.t("打开交互终端", "Open Interactive Terminal"), action: #selector(openTerminal)))
        menu.addItem(.separator())

        let toggleTitle = state.isActive
            ? L10n.t("停止后台服务", "Stop Backend")
            : L10n.t("启动后台服务", "Start Backend")
        menu.addItem(makeMenuItem(toggleTitle, action: #selector(toggleService)))
        menu.addItem(makeMenuItem(L10n.t("重启后台服务", "Restart Backend"), action: #selector(restartService)))
        return menu
    }

    func confirmTerminationIfNeeded() -> NSApplication.TerminateReply {
        shouldStopExternalOnQuit = false

        if ConfigStore.shared.smartQuitProtection && state.isHealthy {
            if let queue = healthMonitor.fetchQueueBusyStatusSync(timeout: 1.0), queue.isBusy {
                let alert = NSAlert()
                alert.messageText = L10n.t("InvokeAI 仍有未完成的任务", "Active InvokeAI Jobs Running")
                alert.informativeText = L10n.t(
                    "当前有 \(queue.inProgress) 个进行中、\(queue.pending) 个排队中的生成任务。退出应用将中断后台服务，确定要继续退出吗？",
                    "There are \(queue.inProgress) in-progress and \(queue.pending) pending jobs. Quitting will interrupt the backend. Continue?"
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

        // Friendly first-run onboarding if InvokeAI root is not configured yet
        if !FileManager.default.isExecutableFile(atPath: cfg.invokeBinPath) {
            state = .idle
            logBuffer.appendSystem("未在 \(cfg.invokeRoot) 检测到 InvokeAI，已展示首次配置引导页。")
            mainWindowController.showOnboardingPage(currentPath: cfg.invokeRoot)
            return
        }

        // Pre-flight port conflict diagnosis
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

        state = .starting
        mainWindowController.showStartingPage(status: "正在启动 invokeai-web…")
        do {
            try processManager.start()
        } catch {
            state = .crashed(exitCode: -1)
            mainWindowController.showErrorPage(
                title: "无法启动 InvokeAI 后端",
                detail: error.localizedDescription,
                showPreferencesButton: true
            )
        }
    }

    @objc func stopService() {
        state = .stopping
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            // Explicit user stop terminates both managed and attached external instances
            self?.processManager.stopSync(includeExternal: true, timeoutSeconds: 5.0)
            DispatchQueue.main.async {
                self?.state = .idle
                self?.mainWindowController.showErrorPage(
                    title: "InvokeAI 后台服务已停止",
                    detail: "后端进程已安全释放内存。点击下方「重启服务」可随时恢复运行。"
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

    @objc func restartService() {
        state = .stopping
        mainWindowController.showStartingPage(status: "正在重启 InvokeAI 后端服务…")
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            self?.processManager.stopSync(includeExternal: true, timeoutSeconds: 5.0)
            Thread.sleep(forTimeInterval: 0.6)
            DispatchQueue.main.async {
                self?.startService()
            }
        }
    }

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
        refreshResourceMetrics()
    }

    private func classifyInstallOrUpgradeProgress(for text: String) -> (Int, String?) {
        let lower = text.lowercased()
        if text.contains("安装成功") || text.contains("已成功更新") || lower.contains("successfully installed") || lower.contains("installed ") {
            return (94, L10n.t("安装完成，正在准备启动 InvokeAI…", "Install complete, starting InvokeAI…"))
        }
        if lower.contains("installing collected") || lower.contains("building wheel") || lower.contains("prepared ") {
            return (78, L10n.t("正在安装与配置依赖包…", "Installing & configuring packages…"))
        }
        if lower.contains("downloading") || lower.contains("fetching") || lower.contains("using cached") {
            return (56, L10n.t("正在下载 InvokeAI 与依赖包…", "Downloading InvokeAI & dependencies…"))
        }
        if lower.contains("resolved ") || lower.contains("collecting ") || lower.contains("resolving") {
            return (36, L10n.t("正在解析依赖关系…", "Resolving dependencies…"))
        }
        if text.contains("虚拟环境") || lower.contains("creating virtual environment") || lower.contains("using cpython") {
            return (22, L10n.t("正在准备 Python 3.12 虚拟环境…", "Preparing Python 3.12 virtual environment…"))
        }
        return (18, nil)
    }

    private func classifyStartupProgress(for text: String) -> (Int, String?) {
        if text.contains("Invoke running on") {
            return (96, L10n.t("画布就绪，正在进入…", "Canvas ready, entering workspace…"))
        }
        if text.contains("Initializing database") || text.contains("Model cache") || text.contains("ModelInstallService") {
            return (78, L10n.t("正在加载数据库与模型缓存…", "Loading database & model cache…"))
        }
        if text.contains("Using torch device") || text.contains("Patchmatch") || text.contains("InvokeAI version") {
            return (48, L10n.t("正在初始化 MPS 图形引擎…", "Initializing MPS / PyTorch runtime…"))
        }
        return (22, nil)
    }

    private func handleQueueStatus(_ status: QueueBusyStatus) {
        if status.isBusy {
            if case .busy = queueState {
                // Already tracking this batch
            } else {
                baselineCompletedCount = status.completed
            }
            queueState = .busy(inProgress: status.inProgress, pending: status.pending)
        } else {
            if case .busy = queueState {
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

    private func applyOnboardingLanguage(_ raw: String) {
        guard let lang = AppLanguage(rawValue: raw) else { return }
        ConfigStore.shared.appLanguage = lang
        NSApp.mainMenu = buildMainMenu()
        statusBarController.rebuildMenu()
        consoleWindowController.refreshLocalization()
        preferencesWindowController.refreshLocalization()
        syncUIWithState()
        mainWindowController.showOnboardingPage(currentPath: ConfigStore.shared.invokeRoot)
    }

    private func applyOnboardingMirrors(pypiRaw: String?, hfRaw: String?) {
        let cfg = ConfigStore.shared
        if let pypi = pypiRaw, let preset = PyPIMirrorPreset(rawValue: pypi) {
            cfg.pypiMirrorPreset = preset
        }
        if let hf = hfRaw, let preset = HFMirrorPreset(rawValue: hf) {
            cfg.hfMirrorPreset = preset
        }
    }

    private func pickDirectoryAndInstallInvokeAI() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = L10n.t("安装到此目录", "Install Here")
        panel.message = L10n.t(
            "请选择或新建 InvokeAI 的安装根目录（推荐 ~/InvokeAI）",
            "Select or create a root directory for InvokeAI (e.g. ~/InvokeAI)"
        )
        panel.directoryURL = URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)

        let finish: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            guard let self = self, response == .OK, let url = panel.url else { return }
            self.runFreshInvokeInstall(into: url.path)
        }

        if let win = mainWindowController.window {
            panel.beginSheetModal(for: win, completionHandler: finish)
        } else {
            panel.begin(completionHandler: finish)
        }
    }

    private func resumePendingInstall() {
        let target = lastInstallTargetRoot ?? ConfigStore.shared.invokeRoot
        runFreshInvokeInstall(into: target)
    }

    private func runFreshInvokeInstall(into targetPath: String) {
        lastInstallTargetRoot = targetPath
        let existingBin = "\(targetPath)/.venv/bin/invokeai-web"
        if FileManager.default.isExecutableFile(atPath: existingBin) {
            ConfigStore.shared.invokeRoot = targetPath
            startService()
            return
        }

        let isResumingVenv = FileManager.default.isExecutableFile(atPath: "\(targetPath)/.venv/bin/python")
        let cfg = ConfigStore.shared
        let mirrorLabel = cfg.effectivePyPIIndexURL != nil
            ? cfg.pypiMirrorPreset.displayName
            : L10n.t("PyPI 官方源", "Official PyPI")

        mainWindowController.showInstallProgressPage(
            title: isResumingVenv
                ? L10n.t("继续安装 InvokeAI", "Resuming InvokeAI Install")
                : L10n.t("正在安装 InvokeAI", "Installing InvokeAI"),
            targetPath: targetPath,
            mirrorLabel: mirrorLabel,
            isResumingVenv: isResumingVenv
        )

        invokeUpdater.installInvokeAI(into: targetPath) { [weak self] outcome, message in
            guard let self = self else { return }
            switch outcome {
            case .succeeded:
                ConfigStore.shared.invokeRoot = targetPath
                self.startService()
            case .cancelled:
                self.mainWindowController.showErrorPage(
                    title: L10n.t("安装已暂停", "Installation Paused"),
                    detail: L10n.t("已下载的部分已保留，随时可点击下方按钮继续安装。", "Already downloaded files are preserved. Click below to continue anytime."),
                    showPreferencesButton: true,
                    showResumeInstallButton: true
                )
            case .failed:
                self.mainWindowController.showErrorPage(
                    title: L10n.t("InvokeAI 安装未完成", "InvokeAI Installation Failed"),
                    detail: message ?? L10n.t("已下载的部分已保留，请查看日志或切换镜像后继续安装。", "Downloaded files are preserved. Check logs or switch mirror and retry."),
                    showPreferencesButton: true,
                    showResumeInstallButton: true
                )
            }
        }
    }

    private func pickRootDirectoryAndStart() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.message = L10n.t("请选择包含 .venv 的 InvokeAI 根目录", "Select your InvokeAI root directory containing .venv")
        let finish: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            guard let self = self, response == .OK, let url = panel.url else { return }
            let binPath = "\(url.path)/.venv/bin/invokeai-web"
            if FileManager.default.isExecutableFile(atPath: binPath) {
                ConfigStore.shared.invokeRoot = url.path
                self.logBuffer.updateLogFilePath(ConfigStore.shared.logFilePath)
                self.startService()
            } else {
                let alert = NSAlert()
                alert.messageText = L10n.t("未检测到 InvokeAI 环境", "InvokeAI Not Found")
                alert.informativeText = L10n.t(
                    "所选目录下未找到 .venv/bin/invokeai-web，请重新选择正确的 InvokeAI 根目录。",
                    "Could not find .venv/bin/invokeai-web inside the selected folder."
                )
                alert.addButton(withTitle: L10n.t("好的", "OK"))
                alert.runModal()
            }
        }
        if let win = mainWindowController.window {
            panel.beginSheetModal(for: win, completionHandler: finish)
        } else {
            panel.begin(completionHandler: finish)
        }
    }

    private func syncUIWithState() {
        statusBarController.updateState(service: state, queue: queueState)
        consoleWindowController.updateState(state)
        refreshResourceMetrics()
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

    private func refreshResourceMetrics() {
        let isExternalHealthy: Bool
        if case .externalAttached = state {
            isExternalHealthy = true
        } else {
            isExternalHealthy = false
        }
        let snapshot = metricsTracker.sample(
            managedPID: processManager.managedPID,
            isExternalHealthy: isExternalHealthy,
            port: ConfigStore.shared.port,
            caffeinateActive: powerAssertion.isActive
        )
        let lanURL: String?
        if ConfigStore.shared.allowLANAccess, state.isHealthy, let ip = NetworkDiagnostics.localLANIPAddress() {
            lanURL = "http://\(ip):\(ConfigStore.shared.port)"
        } else {
            lanURL = nil
        }
        statusBarController.updateMetrics(snapshot: snapshot, lanURL: lanURL)
        consoleWindowController.updateMemorySummary(snapshot.consoleSummary)
    }

    // MARK: - Window & Utility Actions
    @objc func showMainWindow() {
        clearUnreadCompletion()
        mainWindowController.showAndFocus()
    }
    @objc func openInDefaultBrowser() { NSWorkspace.shared.open(ConfigStore.shared.baseURL) }
    @objc func showConsoleWindow() { consoleWindowController.showAndFocus() }
    @objc func showPreferences() { preferencesWindowController.showAndFocus() }
    @objc func openTerminal() { TerminalLauncher.openInteractiveTerminal() }
    @objc func openRootDirectory() { NSWorkspace.shared.open(URL(fileURLWithPath: ConfigStore.shared.invokeRoot)) }
    @objc func openOutputsDirectory() { NSWorkspace.shared.open(URL(fileURLWithPath: ConfigStore.shared.outputsDirPath)) }

    @objc func copyLatestOutput() {
        guard let url = OutputFinder.latestOutputImageURL(in: ConfigStore.shared.outputsDirPath) else {
            NSSound.beep()
            logBuffer.appendSystem("输出目录中未找到可复制的图片。")
            return
        }
        if OutputFinder.copyImageToPasteboard(url) {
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

    @objc func checkForUpdates() {
        UpdateChecker.checkForUpdatesInteractive()
    }

    private var currentRunningInvokeVersion: String? {
        switch state {
        case .running(_, let v), .externalAttached(let v):
            return v
        default:
            return nil
        }
    }

    @objc func checkInvokeAIUpdates() {
        if invokeUpdater.isUpdating {
            showConsoleWindow()
            return
        }

        let cfg = ConfigStore.shared
        guard FileManager.default.isExecutableFile(atPath: cfg.invokeBinPath) else {
            let alert = NSAlert()
            alert.messageText = L10n.t("未检测到 InvokeAI 环境", "InvokeAI Not Found")
            alert.informativeText = L10n.t(
                "请先在偏好设置中选择正确的 InvokeAI 根目录（包含 .venv）。",
                "Please select a valid InvokeAI root directory (containing .venv) in Settings first."
            )
            alert.addButton(withTitle: L10n.t("打开偏好设置", "Open Settings"))
            alert.addButton(withTitle: L10n.t("取消", "Cancel"))
            if alert.runModal() == .alertFirstButtonReturn {
                showPreferences()
            }
            return
        }

        logBuffer.appendSystem("正在查询 InvokeAI 最新版本…")
        invokeUpdater.checkLatestVersion(runningVersion: currentRunningInvokeVersion) { [weak self] result in
            guard let self = self else { return }

            if let latest = result.latestVersion {
                if result.hasUpdate {
                    let currentText = result.localVersion.map { "v\($0)" } ?? L10n.t("未知版本", "unknown")
                    let alert = NSAlert()
                    alert.messageText = L10n.t("发现新版 InvokeAI v\(latest)", "InvokeAI v\(latest) Available")
                    alert.informativeText = L10n.t(
                        "当前版本：\(currentText)\n最新版本：v\(latest)\n查询来源：\(result.sourceLabel)\n\n点击「立即更新」后，Bistre 将自动停止后台服务、备份 invokeai.db 数据库、在实时日志控制台执行升级，完成后自动重启服务。",
                        "Current: \(currentText)\nLatest: v\(latest)\nSource: \(result.sourceLabel)\n\nBistre will stop the backend, back up invokeai.db, run the upgrade in Live Logs, and restart automatically."
                    )
                    alert.addButton(withTitle: L10n.t("立即更新", "Update Now"))
                    alert.addButton(withTitle: L10n.t("查看更新日志", "Release Notes"))
                    alert.addButton(withTitle: L10n.t("稍后再说", "Later"))

                    let resp = alert.runModal()
                    if resp == .alertFirstButtonReturn {
                        self.confirmAndStartInvokeUpgrade(currentVersion: result.localVersion, targetVersion: latest)
                    } else if resp == .alertSecondButtonReturn {
                        NSWorkspace.shared.open(result.releaseNotesURL)
                    }
                } else {
                    let currentText = result.localVersion.map { "v\($0)" } ?? "v\(latest)"
                    let alert = NSAlert()
                    alert.messageText = L10n.t("InvokeAI 已是最新版本", "InvokeAI Is Up to Date")
                    alert.informativeText = L10n.t(
                        "当前本地版本 \(currentText) 已是最新正式版。\n查询来源：\(result.sourceLabel)",
                        "Your local InvokeAI (\(currentText)) is already up to date.\nSource: \(result.sourceLabel)"
                    )
                    alert.addButton(withTitle: L10n.t("好的", "OK"))
                    alert.addButton(withTitle: L10n.t("查看更新日志", "Release Notes"))
                    if alert.runModal() == .alertSecondButtonReturn {
                        NSWorkspace.shared.open(result.releaseNotesURL)
                    }
                }
            } else {
                let alert = NSAlert()
                alert.messageText = L10n.t("检查 InvokeAI 更新失败", "Failed to Check InvokeAI Updates")
                alert.informativeText = L10n.t(
                    "无法从 \(result.sourceLabel) 获取最新版本信息。\n\(result.errorMessage ?? "")\n\n你可以在「偏好设置 → PyPI 镜像源」中切换国内镜像后重试。",
                    "Could not fetch latest version from \(result.sourceLabel).\n\(result.errorMessage ?? "")\n\nYou can try switching the PyPI mirror in Settings."
                )
                alert.addButton(withTitle: L10n.t("打开偏好设置", "Open Settings"))
                alert.addButton(withTitle: L10n.t("关闭", "Close"))
                if alert.runModal() == .alertFirstButtonReturn {
                    self.showPreferences()
                }
            }
        }
    }

    private func confirmAndStartInvokeUpgrade(currentVersion: String?, targetVersion: String) {
        if case .busy(let inProgress, let pending) = queueState {
            let alert = NSAlert()
            alert.messageText = L10n.t("InvokeAI 当前正在生图", "InvokeAI Jobs Are Running")
            alert.informativeText = L10n.t(
                "当前有 \(inProgress) 个进行中、\(pending) 个排队中的任务。立即更新将停止后台服务并中断当前任务，确定继续吗？",
                "There are \(inProgress) active and \(pending) queued jobs. Updating now will stop the backend. Continue?"
            )
            alert.addButton(withTitle: L10n.t("停止任务并更新", "Stop Jobs & Update"))
            alert.addButton(withTitle: L10n.t("取消", "Cancel"))
            if alert.runModal() != .alertFirstButtonReturn {
                return
            }
        }

        let cfg = ConfigStore.shared
        let mirrorLabel = cfg.effectivePyPIIndexURL != nil
            ? cfg.pypiMirrorPreset.displayName
            : L10n.t("PyPI 官方源", "Official PyPI")

        state = .stopping
        mainWindowController.showInstallProgressPage(
            title: L10n.t("正在更新 InvokeAI 至 v\(targetVersion)", "Updating InvokeAI to v\(targetVersion)"),
            targetPath: cfg.invokeRoot,
            mirrorLabel: mirrorLabel,
            isResumingVenv: true
        )

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }
            self.processManager.stopSync(includeExternal: true, timeoutSeconds: 5.0)

            DispatchQueue.main.async {
                self.state = .idle
                self.invokeUpdater.upgradeInvokeAI(
                    currentVersion: currentVersion,
                    targetVersion: targetVersion
                ) { [weak self] outcome, message in
                    guard let self = self else { return }
                    switch outcome {
                    case .succeeded:
                        self.startService()
                    case .cancelled:
                        self.mainWindowController.showErrorPage(
                            title: L10n.t("InvokeAI 更新已取消", "InvokeAI Update Cancelled"),
                            detail: message ?? L10n.t("已下载的依赖包已保留本地缓存，可随时重启原版本或再次更新。", "Downloaded packages are cached locally. You can restart or update again anytime."),
                            showPreferencesButton: true
                        )
                    case .failed:
                        self.mainWindowController.showErrorPage(
                            title: L10n.t("InvokeAI 更新未完成", "InvokeAI Update Failed"),
                            detail: message ?? L10n.t("请打开实时日志查看详细输出。", "Open Live Logs for detailed output."),
                            showPreferencesButton: true
                        )
                    }
                }
            }
        }
    }
    @objc func reloadWebView() { mainWindowController.reload() }
    @objc func hardReloadWebView() { mainWindowController.hardReload() }
    @objc func zoomIn() { mainWindowController.zoomIn() }
    @objc func zoomOut() { mainWindowController.zoomOut() }
    @objc func resetZoom() { mainWindowController.resetZoom() }

    @objc func showAbout() {
        let alert = NSAlert()
        alert.messageText = "Bistre"
        alert.informativeText = L10n.t(
            """
            非官方 InvokeAI 原生 macOS 桌面端

            根目录：\(ConfigStore.shared.invokeRoot)
            服务地址：\(ConfigStore.shared.baseURLString)
            状态：\(state.statusDescription)
            全局热键：⌃⌥I (Control + Option + I)
            """,
            """
            Unofficial native macOS desktop client for InvokeAI

            Root: \(ConfigStore.shared.invokeRoot)
            Server: \(ConfigStore.shared.baseURLString)
            Status: \(state.statusDescription)
            Global Hotkey: ⌃⌥I (Control + Option + I)
            """
        )
        alert.addButton(withTitle: L10n.t("好的", "OK"))
        alert.runModal()
    }

    // MARK: - Main Menu Bar
    private func buildMainMenu() -> NSMenu {
        let mainMenu = NSMenu()

        // 1. App Menu
        let appItem = NSMenuItem()
        let appMenu = NSMenu(title: "Bistre")
        appMenu.addItem(makeMenuItem(L10n.t("关于 Bistre", "About Bistre"), action: #selector(showAbout)))
        appMenu.addItem(makeMenuItem(L10n.t("检查 Bistre 更新…", "Check Bistre Updates…"), action: #selector(checkForUpdates)))
        appMenu.addItem(.separator())
        appMenu.addItem(makeMenuItem(L10n.t("偏好设置…", "Settings…"), action: #selector(showPreferences), key: ","))
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: L10n.t("隐藏 Bistre", "Hide Bistre"), action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        let hideOthers = NSMenuItem(title: L10n.t("隐藏其他", "Hide Others"), action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
        hideOthers.keyEquivalentModifierMask = [.command, .option]
        appMenu.addItem(hideOthers)
        appMenu.addItem(withTitle: L10n.t("全部显示", "Show All"), action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: L10n.t("退出 Bistre", "Quit Bistre"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        mainMenu.addItem(appItem)

        // 2. Edit Menu
        let editItem = NSMenuItem()
        let editMenu = NSMenu(title: L10n.t("编辑", "Edit"))
        editMenu.addItem(withTitle: L10n.t("撤销", "Undo"), action: Selector(("undo:")), keyEquivalent: "z")
        let redo = NSMenuItem(title: L10n.t("重做", "Redo"), action: Selector(("redo:")), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        editMenu.addItem(redo)
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: L10n.t("剪切", "Cut"), action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: L10n.t("复制", "Copy"), action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: L10n.t("粘贴", "Paste"), action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: L10n.t("全选", "Select All"), action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = editMenu
        mainMenu.addItem(editItem)

        // 3. View Menu
        let viewItem = NSMenuItem()
        let viewMenu = NSMenu(title: L10n.t("视图", "View"))
        viewMenu.addItem(makeMenuItem(L10n.t("重新加载页面", "Reload Page"), action: #selector(reloadWebView), key: "r"))
        let hardReload = makeMenuItem(L10n.t("强制刷新页面", "Hard Reload Page"), action: #selector(hardReloadWebView), key: "r")
        hardReload.keyEquivalentModifierMask = [.command, .shift]
        viewMenu.addItem(hardReload)
        viewMenu.addItem(.separator())
        viewMenu.addItem(makeMenuItem(L10n.t("放大", "Zoom In"), action: #selector(zoomIn), key: "+"))
        viewMenu.addItem(makeMenuItem(L10n.t("缩小", "Zoom Out"), action: #selector(zoomOut), key: "-"))
        let actualSize = makeMenuItem("", action: #selector(resetZoom), key: "0")
        actualSizeMenuItem = actualSize
        updateActualSizeMenuTitle(percent: mainWindowController.currentZoomPercent)
        viewMenu.addItem(actualSize)
        viewMenu.addItem(.separator())
        let fullScreen = NSMenuItem(title: L10n.t("进入全屏", "Toggle Full Screen"), action: #selector(NSWindow.toggleFullScreen(_:)), keyEquivalent: "f")
        fullScreen.keyEquivalentModifierMask = [.command, .control]
        viewMenu.addItem(fullScreen)
        viewItem.submenu = viewMenu
        mainMenu.addItem(viewItem)

        // 4. Service Menu
        let serviceItem = NSMenuItem()
        let serviceMenu = NSMenu(title: L10n.t("服务", "Backend"))
        serviceMenu.addItem(makeMenuItem(L10n.t("在默认浏览器中打开", "Open in Default Browser"), action: #selector(openInDefaultBrowser)))
        serviceMenu.addItem(makeMenuItem(L10n.t("实时日志与控制台", "Live Logs & Console"), action: #selector(showConsoleWindow), key: "l"))
        serviceMenu.addItem(makeMenuItem(L10n.t("打开交互终端", "Open Interactive Terminal"), action: #selector(openTerminal), key: "t"))
        serviceMenu.addItem(.separator())
        serviceMenu.addItem(makeMenuItem(L10n.t("重启后台服务", "Restart Backend"), action: #selector(restartService)))
        serviceMenu.addItem(makeMenuItem(L10n.t("启动 / 停止后台服务", "Start / Stop Backend"), action: #selector(toggleService)))
        serviceMenu.addItem(makeMenuItem(L10n.t("检查 InvokeAI 更新…", "Check InvokeAI Updates…"), action: #selector(checkInvokeAIUpdates)))
        serviceMenu.addItem(.separator())
        serviceMenu.addItem(makeMenuItem(L10n.t("复制最新出图", "Copy Latest Image"), action: #selector(copyLatestOutput)))
        serviceMenu.addItem(makeMenuItem(L10n.t("复制诊断报告", "Copy Diagnostics Report"), action: #selector(copyDiagnosticsReport)))
        serviceMenu.addItem(.separator())
        serviceMenu.addItem(makeMenuItem(L10n.t("打开 InvokeAI 目录", "Open InvokeAI Folder"), action: #selector(openRootDirectory)))
        serviceMenu.addItem(makeMenuItem(L10n.t("打开输出目录", "Open Outputs Folder"), action: #selector(openOutputsDirectory)))
        serviceItem.submenu = serviceMenu
        mainMenu.addItem(serviceItem)

        // 5. Window Menu
        let windowItem = NSMenuItem()
        let windowMenu = NSMenu(title: L10n.t("窗口", "Window"))
        windowMenu.addItem(makeMenuItem(L10n.t("显示主窗口", "Show Main Window"), action: #selector(showMainWindow), key: "1"))
        windowMenu.addItem(withTitle: L10n.t("最小化", "Minimize"), action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowMenu.addItem(withTitle: L10n.t("隐藏当前窗口", "Hide Window"), action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        windowItem.submenu = windowMenu
        mainMenu.addItem(windowItem)

        NSApp.windowsMenu = windowMenu
        return mainMenu
    }

    private func updateActualSizeMenuTitle(percent: Int) {
        if percent == 100 {
            actualSizeMenuItem?.title = L10n.t("实际大小", "Actual Size")
        } else {
            actualSizeMenuItem?.title = L10n.t("实际大小 (\(percent)%)", "Actual Size (\(percent)%)")
        }
    }

    private func makeMenuItem(_ title: String, action: Selector, key: String = "") -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self
        return item
    }
}
