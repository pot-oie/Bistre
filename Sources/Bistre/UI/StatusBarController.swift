import Cocoa

final class StatusBarController {
    private let statusItem: NSStatusItem
    private let statusMenuItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private let toggleMenuItem = NSMenuItem(title: "", action: #selector(handleToggle), keyEquivalent: "")
    private var lastState: ServiceState = .idle

    var onOpenMainWindow: (() -> Void)?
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

    private func setupButton() {
        guard let button = statusItem.button else { return }
        button.title = ""
        button.imagePosition = .imageOnly
        button.image = makeStatusIcon(for: .idle)
        button.toolTip = "Bistre"
    }

    func rebuildMenu() {
        let menu = NSMenu()

        statusMenuItem.isEnabled = false
        menu.addItem(statusMenuItem)
        menu.addItem(.separator())

        menu.addItem(makeItem(L10n.t("显示主窗口", "Show Main Window"), action: #selector(handleOpenMain), key: "1"))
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
        updateState(lastState)
    }

    private func makeItem(_ title: String, action: Selector, key: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self
        return item
    }

    func updateState(_ state: ServiceState) {
        lastState = state
        statusItem.button?.image = makeStatusIcon(for: state)
        statusItem.button?.toolTip = "Bistre · \(state.statusDescription)"
        statusMenuItem.title = state.statusDescription

        switch state {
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
    }

    private func badgeColor(for state: ServiceState) -> NSColor? {
        switch state {
        case .idle:
            return nil
        case .starting, .stopping:
            return NSColor.systemOrange
        case .running, .externalAttached:
            return NSColor.systemGreen
        case .crashed, .portConflict:
            return NSColor.systemRed
        }
    }

    private func makeStatusIcon(for state: ServiceState) -> NSImage {
        let size = NSSize(width: 18, height: 18)
        let dotColor = badgeColor(for: state)

        let image = NSImage(size: size, flipped: true) { rect in
            let fg: NSColor = (state == .idle)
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

            if let dotColor = dotColor {
                let dotRect = NSRect(x: rect.maxX - 5.2, y: rect.maxY - 5.2, width: 4.8, height: 4.8)
                let cutoutRect = dotRect.insetBy(dx: -1.1, dy: -1.1)

                NSGraphicsContext.current?.compositingOperation = .clear
                NSBezierPath(ovalIn: cutoutRect).fill()

                NSGraphicsContext.current?.compositingOperation = .sourceOver
                dotColor.setFill()
                NSBezierPath(ovalIn: dotRect).fill()
            }

            return true
        }

        image.isTemplate = (dotColor == nil)
        return image
    }

    @objc private func handleOpenMain() { onOpenMainWindow?() }
    @objc private func handleOpenConsole() { onOpenConsole?() }
    @objc private func handleOpenTerminal() { onOpenTerminal?() }
    @objc private func handleToggle() { onToggleService?() }
    @objc private func handleRestart() { onRestartService?() }
    @objc private func handleOpenRoot() { onOpenRootDir?() }
    @objc private func handleOpenOutputs() { onOpenOutputsDir?() }
    @objc private func handleOpenPrefs() { onOpenPreferences?() }
    @objc private func handleQuit() { onQuit?() }
}
