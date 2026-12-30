import Cocoa

final class StatusBarController {
    private let statusItem: NSStatusItem
    private let statusMenuItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private let toggleMenuItem = NSMenuItem(title: "", action: #selector(handleToggle), keyEquivalent: "")

    private var serviceState: ServiceState = .idle
    private var queueState: QueueActivityState = .idle

    // Lightweight low-frequency breathing timer (only runs during starting/stopping/busy)
    private var pulseTimer: Timer?
    private var pulsePhase: Double = 0.0

    var onOpenMainWindow: (() -> Void)?
    var onOpenInBrowser: (() -> Void)?
    var onOpenConsole: (() -> Void)?
    var onOpenTerminal: (() -> Void)?
    var onToggleService: (() -> Void)?
    var onRestartService: (() -> Void)?
    var onOpenRootDir: (() -> Void)?
    var onOpenOutputsDir: (() -> Void)?
    var onOpenPreferences: (() -> Void)?
    var onQuit: (() -> Void)?

    init() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        setupButton()
        rebuildMenu()
    }

    deinit {
        pulseTimer?.invalidate()
    }

    private func setupButton() {
        guard let button = statusItem.button else { return }
        button.title = ""
        button.imagePosition = .imageOnly
        button.image = makeStatusIcon(dotAlpha: 1.0)
        button.toolTip = "Bistre"
    }

    func rebuildMenu() {
        let menu = NSMenu()

        statusMenuItem.isEnabled = false
        menu.addItem(statusMenuItem)
        menu.addItem(.separator())

        menu.addItem(makeItem(L10n.t("显示主窗口", "Show Main Window"), action: #selector(handleOpenMain), key: "1"))
        menu.addItem(makeItem(L10n.t("在默认浏览器中打开", "Open in Default Browser"), action: #selector(handleOpenBrowser), key: ""))
        menu.addItem(makeItem(L10n.t("实时日志与控制台", "Live Logs & Console"), action: #selector(handleOpenConsole), key: "l"))
        menu.addItem(makeItem(L10n.t("打开交互终端", "Open Interactive Terminal"), action: #selector(handleOpenTerminal), key: "t"))
        menu.addItem(.separator())

        toggleMenuItem.target = self
        menu.addItem(toggleMenuItem)
        menu.addItem(makeItem(L10n.t("重启后台服务", "Restart Backend"), action: #selector(handleRestart), key: ""))
        menu.addItem(.separator())

        menu.addItem(makeItem(L10n.t("打开 InvokeAI 目录", "Open InvokeAI Folder"), action: #selector(handleOpenRoot), key: ""))
        menu.addItem(makeItem(L10n.t("打开输出目录", "Open Outputs Folder"), action: #selector(handleOpenOutputs), key: ""))
        menu.addItem(makeItem(L10n.t("偏好设置…", "Settings…"), action: #selector(handleOpenPrefs), key: ","))
        menu.addItem(.separator())

        menu.addItem(makeItem(L10n.t("退出 Bistre", "Quit Bistre"), action: #selector(handleQuit), key: "q"))

        statusItem.menu = menu
        updateState(service: serviceState, queue: queueState)
    }

    private func makeItem(_ title: String, action: Selector, key: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self
        return item
    }

    func updateState(service: ServiceState, queue: QueueActivityState) {
        self.serviceState = service
        self.queueState = queue

        let combinedSummary = statusSummary(service: service, queue: queue)
        statusMenuItem.title = combinedSummary
        statusItem.button?.toolTip = "Bistre · \(combinedSummary)"

        switch service {
        case .idle, .crashed, .portConflict:
            toggleMenuItem.title = L10n.t("启动后台服务", "Start Backend")
            toggleMenuItem.isEnabled = true
        case .stopping:
            toggleMenuItem.title = L10n.t("正在停止…", "Stopping…")
            toggleMenuItem.isEnabled = false
        case .starting, .running, .externalAttached:
            toggleMenuItem.title = L10n.t("停止后台服务", "Stop Backend")
            toggleMenuItem.isEnabled = true
        }

        updateBreathingTimer()
        renderIcon(dotAlpha: 1.0)
    }

    private func statusSummary(service: ServiceState, queue: QueueActivityState) -> String {
        if service.isHealthy, let queueText = queue.statusLabel {
            return queueText
        }
        return service.statusDescription
    }

    // MARK: - 6-State Signal Dot Spec
    private struct SignalStyle {
        let dimmedFrame: Bool
        let dotColor: NSColor?
        let shouldBreathe: Bool
    }

    private func currentSignalStyle() -> SignalStyle {
        switch serviceState {
        case .idle:
            // 1. Stopped: 42% translucent frame, no dot
            return SignalStyle(dimmedFrame: true, dotColor: nil, shouldBreathe: false)
        case .starting, .stopping:
            // 2. Starting/Stopping: solid frame + amber dot (slow breathing)
            return SignalStyle(dimmedFrame: false, dotColor: NSColor.systemOrange, shouldBreathe: true)
        case .crashed, .portConflict:
            // 6. Error/Conflict: solid frame + coral red dot (steady)
            return SignalStyle(dimmedFrame: false, dotColor: NSColor.systemRed, shouldBreathe: false)
        case .running, .externalAttached:
            switch queueState {
            case .busy:
                // 4. Generating: solid frame + sky blue dot (slow breathing)
                return SignalStyle(
                    dimmedFrame: false,
                    dotColor: NSColor(srgbRed: 0.22, green: 0.74, blue: 0.97, alpha: 1.0),
                    shouldBreathe: true
                )
            case .completedUnread:
                // 5. Completed unread: solid frame + Bistre caramel gold dot (steady)
                return SignalStyle(
                    dimmedFrame: false,
                    dotColor: NSColor(srgbRed: 0.78, green: 0.51, blue: 0.30, alpha: 1.0),
                    shouldBreathe: false
                )
            case .idle:
                // 3. Running idle: solid frame + Apple green dot (steady)
                return SignalStyle(dimmedFrame: false, dotColor: NSColor.systemGreen, shouldBreathe: false)
            }
        }
    }

    private func updateBreathingTimer() {
        let needsBreath = currentSignalStyle().shouldBreathe
        if needsBreath && pulseTimer == nil {
            pulsePhase = 0.0
            pulseTimer = Timer.scheduledTimer(withTimeInterval: 0.08, repeats: true) { [weak self] _ in
                guard let self = self else { return }
                self.pulsePhase += 0.16
                // Gentle sine wave between 0.38 and 1.0 (~3.1s period)
                let alpha = CGFloat(0.69 + 0.31 * cos(self.pulsePhase))
                self.renderIcon(dotAlpha: alpha)
            }
        } else if !needsBreath && pulseTimer != nil {
            pulseTimer?.invalidate()
            pulseTimer = nil
            pulsePhase = 0.0
        }
    }

    private func renderIcon(dotAlpha: CGFloat) {
        statusItem.button?.image = makeStatusIcon(dotAlpha: dotAlpha)
    }

    private func makeStatusIcon(dotAlpha: CGFloat) -> NSImage {
        let size = NSSize(width: 18, height: 18)
        let style = currentSignalStyle()

        let image = NSImage(size: size, flipped: true) { rect in
            let fg: NSColor = style.dimmedFrame
                ? NSColor.labelColor.withAlphaComponent(0.42)
                : NSColor.labelColor

            let frameRect = NSRect(x: 2.2, y: 2.2, width: 13.6, height: 13.6)
            let frame = NSBezierPath(roundedRect: frameRect, xRadius: 3.5, yRadius: 3.5)
            frame.lineWidth = 1.75
            fg.setStroke()
            frame.stroke()

            let r: CGFloat = 2.55
            let centerDot = NSRect(x: rect.midX - r, y: rect.midY - r, width: r * 2, height: r * 2)
            fg.setFill()
            NSBezierPath(ovalIn: centerDot).fill()

            if let dotColor = style.dotColor {
                let dotRect = NSRect(x: rect.maxX - 5.2, y: rect.maxY - 5.2, width: 4.8, height: 4.8)
                let cutoutRect = dotRect.insetBy(dx: -1.1, dy: -1.1)

                NSGraphicsContext.current?.compositingOperation = .clear
                NSBezierPath(ovalIn: cutoutRect).fill()

                NSGraphicsContext.current?.compositingOperation = .sourceOver
                dotColor.withAlphaComponent(dotAlpha).setFill()
                NSBezierPath(ovalIn: dotRect).fill()
            }

            return true
        }

        image.isTemplate = (style.dotColor == nil)
        return image
    }

    @objc private func handleOpenMain() { onOpenMainWindow?() }
    @objc private func handleOpenBrowser() { onOpenInBrowser?() }
    @objc private func handleOpenConsole() { onOpenConsole?() }
    @objc private func handleOpenTerminal() { onOpenTerminal?() }
    @objc private func handleToggle() { onToggleService?() }
    @objc private func handleRestart() { onRestartService?() }
    @objc private func handleOpenRoot() { onOpenRootDir?() }
    @objc private func handleOpenOutputs() { onOpenOutputsDir?() }
    @objc private func handleOpenPrefs() { onOpenPreferences?() }
    @objc private func handleQuit() { onQuit?() }
}
