import Cocoa

final class AppCoordinator: NSObject {
    let logBuffer: LogRingBuffer
    let processManager: BackendProcessManager
    let healthMonitor: HealthMonitor
    let systemEvents: SystemEventMonitor
    let mainWindowController: MainWebWindowController
    let consoleWindowController: ConsoleWindowController
    let preferencesWindowController: PreferencesWindowController
    let statusBarController: StatusBarController

    private var state: ServiceState = .idle {
        didSet {
            if state != oldValue {
                syncUIWithState()
            }
        }
    }

    private var logSubscriptionId: UUID?
    private var shouldStopExternalOnQuit = false

    override init() {
        let cfg = ConfigStore.shared
        self.logBuffer = LogRingBuffer(logFilePath: cfg.logFilePath)
        self.processManager = BackendProcessManager(logBuffer: logBuffer)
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

        systemEvents.onSystemWake = { [weak self] in
            self?.handleSystemWake()
        }

        systemEvents.onGlobalHotkey = { [weak self] in
            self?.mainWindowController.toggleVisibility()
        }

        mainWindowController.bridge.onRequestRestart = { [weak self] in self?.restartService() }
        mainWindowController.bridge.onRequestOpenConsole = { [weak self] in self?.showConsoleWindow() }
        mainWindowController.bridge.onRequestOpenPreferences = { [weak self] in self?.showPreferences() }

        consoleWindowController.onOpenMainWindow = { [weak self] in self?.showMainWindow() }
        consoleWindowController.onOpenTerminal = { TerminalLauncher.openInteractiveTerminal() }
        consoleWindowController.onToggleService = { [weak self] in self?.toggleService() }
        consoleWindowController.onRestartService = { [weak self] in self?.restartService() }

        statusBarController.onOpenMainWindow = { [weak self] in self?.showMainWindow() }
        statusBarController.onOpenConsole = { [weak self] in self?.showConsoleWindow() }
        statusBarController.onOpenTerminal = { TerminalLauncher.openInteractiveTerminal() }
        statusBarController.onToggleService = { [weak self] in self?.toggleService() }
        statusBarController.onRestartService = { [weak self] in self?.restartService() }
        statusBarController.onOpenRootDir = { [weak self] in self?.openRootDirectory() }
        statusBarController.onOpenOutputsDir = { [weak self] in self?.openOutputsDirectory() }
        statusBarController.onOpenPreferences = { [weak self] in self?.showPreferences() }
        statusBarController.onQuit = { NSApp.terminate(nil) }

        preferencesWindowController.onSettingsChanged = { [weak self] needsRestart in
            guard let self = self else { return }
            let cfg = ConfigStore.shared
            self.mainWindowController.setWebInspectorEnabled(cfg.webInspectorEnabled)
            self.mainWindowController.applyTitlebarStyle()
            self.systemEvents.setGlobalHotkeyEnabled(cfg.globalHotkeyEnabled)
            self.logBuffer.updateLogFilePath(cfg.logFilePath)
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
            guard let self = self, self.state == .starting else { return }
            if let lastLine = chunk
                .components(separatedBy: .newlines)
                .map({ $0.trimmingCharacters(in: .whitespacesAndNewlines) })
                .last(where: { !$0.isEmpty }) {
                let preview = String(lastLine.prefix(96))
                self.mainWindowController.updateStartingStatus(preview)
            }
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
        healthMonitor.stop()
        systemEvents.setGlobalHotkeyEnabled(false)
        state = .stopping
        processManager.stopSync(includeExternal: shouldStopExternalOnQuit, timeoutSeconds: 5.0)
    }

    // MARK: - Service Operations
    @objc func startService() {
        guard !processManager.isManagedProcessRunning else { return }

        let cfg = ConfigStore.shared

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
                        self.logBuffer.appendSystem("启动中止：端口 \(cfg.port) 已被其他非 InvokeAI 程序占用。")
                        self.mainWindowController.showErrorPage(
                            title: "端口 \(cfg.port) 已被占用",
                            detail: "检测到本地 \(cfg.host):\(cfg.port) 已被其他程序监听，因此无法启动 InvokeAI。\n请关闭占用该端口的程序，或点击下方「打开偏好设置」更换服务端口。",
                            showPreferencesButton: true
                        )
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
    }

    private func syncUIWithState() {
        statusBarController.updateState(state)
        consoleWindowController.updateState(state)
        switch state {
        case .running(_, let v), .externalAttached(let v):
            mainWindowController.window?.title = v.map { "Bistre · InvokeAI v\($0)" } ?? "Bistre"
        case .starting:
            mainWindowController.window?.title = "Bistre — 正在启动…"
        case .stopping:
            mainWindowController.window?.title = "Bistre — 正在停止…"
        case .idle:
            mainWindowController.window?.title = "Bistre — 已停止"
        case .portConflict(let p):
            mainWindowController.window?.title = "Bistre — 端口 \(p) 冲突"
        case .crashed:
            mainWindowController.window?.title = "Bistre — 服务异常"
        }
    }

    // MARK: - Window & Utility Actions
    @objc func showMainWindow() { mainWindowController.showAndFocus() }
    @objc func showConsoleWindow() { consoleWindowController.showAndFocus() }
    @objc func showPreferences() { preferencesWindowController.showAndFocus() }
    @objc func openTerminal() { TerminalLauncher.openInteractiveTerminal() }
    @objc func openRootDirectory() { NSWorkspace.shared.open(URL(fileURLWithPath: ConfigStore.shared.invokeRoot)) }
    @objc func openOutputsDirectory() { NSWorkspace.shared.open(URL(fileURLWithPath: ConfigStore.shared.outputsDirPath)) }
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
        viewMenu.addItem(makeMenuItem(L10n.t("实际大小", "Actual Size"), action: #selector(resetZoom), key: "0"))
        viewMenu.addItem(.separator())
        let fullScreen = NSMenuItem(title: L10n.t("进入全屏", "Toggle Full Screen"), action: #selector(NSWindow.toggleFullScreen(_:)), keyEquivalent: "f")
        fullScreen.keyEquivalentModifierMask = [.command, .control]
        viewMenu.addItem(fullScreen)
        viewItem.submenu = viewMenu
        mainMenu.addItem(viewItem)

        // 4. Service Menu
        let serviceItem = NSMenuItem()
        let serviceMenu = NSMenu(title: L10n.t("服务", "Backend"))
        serviceMenu.addItem(makeMenuItem(L10n.t("实时日志与控制台", "Live Logs & Console"), action: #selector(showConsoleWindow), key: "l"))
        serviceMenu.addItem(makeMenuItem(L10n.t("打开交互终端", "Open Interactive Terminal"), action: #selector(openTerminal), key: "t"))
        serviceMenu.addItem(.separator())
        serviceMenu.addItem(makeMenuItem(L10n.t("重启后台服务", "Restart Backend"), action: #selector(restartService)))
        serviceMenu.addItem(makeMenuItem(L10n.t("启动 / 停止后台服务", "Start / Stop Backend"), action: #selector(toggleService)))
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

    private func makeMenuItem(_ title: String, action: Selector, key: String = "") -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self
        return item
    }
}
