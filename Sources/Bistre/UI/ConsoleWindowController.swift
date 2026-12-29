import Cocoa

final class ConsoleWindowController: NSWindowController, NSSearchFieldDelegate {
    private let logBuffer: LogRingBuffer
    private var subscriptionId: UUID?

    private let textView = NSTextView()
    private let scrollView = NSScrollView()
    private let statusDotView = NSImageView()
    private let statusLabel = NSTextField(labelWithString: "初始化中…")
    private let searchField = NSSearchField()
    private let toggleButton = NSButton()

    private var currentFilter: String = ""

    var onOpenMainWindow: (() -> Void)?
    var onOpenTerminal: (() -> Void)?
    var onToggleService: (() -> Void)?
    var onRestartService: (() -> Void)?

    init(logBuffer: LogRingBuffer) {
        self.logBuffer = logBuffer

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 920, height: 560),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "Bistre 实时日志与控制台"
        window.minSize = NSSize(width: 680, height: 380)
        window.appearance = NSAppearance(named: .darkAqua)
        window.titlebarAppearsTransparent = true
        window.backgroundColor = NSColor(calibratedRed: 0.09, green: 0.09, blue: 0.11, alpha: 1.0)
        window.isReleasedWhenClosed = false
        if !window.setFrameUsingName("BistreConsoleWindow") {
            window.center()
        }
        window.setFrameAutosaveName("BistreConsoleWindow")

        super.init(window: window)
        setupUI()
        bindLogBuffer()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        if let id = subscriptionId {
            logBuffer.unsubscribe(id)
        }
    }

    private func setupUI() {
        guard let contentView = window?.contentView else { return }

        let topBar = NSView()
        topBar.translatesAutoresizingMaskIntoConstraints = false

        statusDotView.translatesAutoresizingMaskIntoConstraints = false
        statusDotView.image = symbolImage("circle.fill", color: .tertiaryLabelColor, size: 9)

        statusLabel.font = NSFont.systemFont(ofSize: 12.5, weight: .medium)
        statusLabel.textColor = .labelColor
        statusLabel.translatesAutoresizingMaskIntoConstraints = false

        let statusStack = NSStackView(views: [statusDotView, statusLabel])
        statusStack.orientation = .horizontal
        statusStack.spacing = 6
        statusStack.alignment = .centerY
        statusStack.translatesAutoresizingMaskIntoConstraints = false

        searchField.placeholderString = "过滤日志…"
        searchField.delegate = self
        searchField.translatesAutoresizingMaskIntoConstraints = false
        searchField.widthAnchor.constraint(equalToConstant: 170).isActive = true

        let openMainBtn = makeIconButton(symbol: "macwindow", tip: "显示主窗口", action: #selector(handleOpenMain))
        let openTermBtn = makeIconButton(symbol: "apple.terminal", tip: "打开交互终端 (已激活 venv)", action: #selector(handleOpenTerm))
        let restartBtn = makeIconButton(symbol: "arrow.clockwise", tip: "重启后台服务", action: #selector(handleRestart))
        let revealLogBtn = makeIconButton(symbol: "doc.text.magnifyingglass", tip: "在访达中显示日志文件", action: #selector(handleRevealLog))
        let clearBtn = makeIconButton(symbol: "trash", tip: "清空控制台日志", action: #selector(handleClear))

        toggleButton.bezelStyle = .texturedRounded
        toggleButton.imagePosition = .imageOnly
        toggleButton.image = symbolImage("stop.fill", size: 12)
        toggleButton.toolTip = "停止后台服务"
        toggleButton.target = self
        toggleButton.action = #selector(handleToggle)

        let stack = NSStackView(views: [searchField, openMainBtn, openTermBtn, toggleButton, restartBtn, revealLogBtn, clearBtn])
        stack.orientation = .horizontal
        stack.spacing = 6
        stack.translatesAutoresizingMaskIntoConstraints = false

        topBar.addSubview(statusStack)
        topBar.addSubview(stack)

        let separator = NSBox()
        separator.boxType = .separator
        separator.translatesAutoresizingMaskIntoConstraints = false

        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.borderType = .noBorder
        scrollView.drawsBackground = true
        scrollView.backgroundColor = NSColor(calibratedRed: 0.08, green: 0.08, blue: 0.10, alpha: 1.0)
        scrollView.translatesAutoresizingMaskIntoConstraints = false

        textView.isEditable = false
        textView.isSelectable = true
        textView.backgroundColor = NSColor(calibratedRed: 0.08, green: 0.08, blue: 0.10, alpha: 1.0)
        textView.textColor = NSColor(calibratedWhite: 0.88, alpha: 1.0)
        textView.font = NSFont.monospacedSystemFont(ofSize: 11.5, weight: .regular)
        textView.textContainerInset = NSSize(width: 14, height: 12)
        textView.autoresizingMask = [.width]
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.textContainer?.widthTracksTextView = true

        scrollView.documentView = textView

        contentView.addSubview(topBar)
        contentView.addSubview(separator)
        contentView.addSubview(scrollView)

        NSLayoutConstraint.activate([
            topBar.topAnchor.constraint(equalTo: contentView.topAnchor),
            topBar.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            topBar.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            topBar.heightAnchor.constraint(equalToConstant: 44),

            statusStack.leadingAnchor.constraint(equalTo: topBar.leadingAnchor, constant: 14),
            statusStack.centerYAnchor.constraint(equalTo: topBar.centerYAnchor),

            stack.trailingAnchor.constraint(equalTo: topBar.trailingAnchor, constant: -14),
            stack.centerYAnchor.constraint(equalTo: topBar.centerYAnchor),

            separator.topAnchor.constraint(equalTo: topBar.bottomAnchor),
            separator.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            separator.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),

            scrollView.topAnchor.constraint(equalTo: separator.bottomAnchor),
            scrollView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor)
        ])
    }

    private func makeIconButton(symbol: String, tip: String, action: Selector) -> NSButton {
        let btn = NSButton()
        btn.bezelStyle = .texturedRounded
        btn.imagePosition = .imageOnly
        btn.image = symbolImage(symbol, size: 13)
        btn.toolTip = tip
        btn.target = self
        btn.action = action
        return btn
    }

    private func symbolImage(_ name: String, color: NSColor? = nil, size: CGFloat = 13) -> NSImage? {
        guard let base = NSImage(systemSymbolName: name, accessibilityDescription: nil) else { return nil }
        var config = NSImage.SymbolConfiguration(pointSize: size, weight: .regular)
        if let color = color {
            config = config.applying(NSImage.SymbolConfiguration(paletteColors: [color]))
        }
        return base.withSymbolConfiguration(config)
    }

    private func bindLogBuffer() {
        renderFullSnapshot()
        subscriptionId = logBuffer.subscribe { [weak self] chunk in
            guard let self = self else { return }
            if self.currentFilter.isEmpty {
                self.appendHighlighted(chunk)
            } else {
                let matched = chunk.components(separatedBy: .newlines)
                    .filter { $0.localizedCaseInsensitiveContains(self.currentFilter) }
                    .joined(separator: "\n")
                if !matched.isEmpty {
                    self.appendHighlighted(matched + "\n")
                }
            }
        }
    }

    func updateState(_ state: ServiceState) {
        statusLabel.stringValue = state.statusDescription
        switch state {
        case .idle:
            statusDotView.image = symbolImage("circle.fill", color: .tertiaryLabelColor, size: 9)
            toggleButton.image = symbolImage("play.fill", size: 12)
            toggleButton.toolTip = "启动后台服务"
            toggleButton.isEnabled = true
        case .crashed, .portConflict:
            statusDotView.image = symbolImage("circle.fill", color: .systemRed, size: 9)
            toggleButton.image = symbolImage("play.fill", size: 12)
            toggleButton.toolTip = "重新启动后台服务"
            toggleButton.isEnabled = true
        case .stopping:
            statusDotView.image = symbolImage("circle.fill", color: .systemOrange, size: 9)
            toggleButton.image = symbolImage("hourglass", size: 12)
            toggleButton.toolTip = "正在停止…"
            toggleButton.isEnabled = false
        case .starting:
            statusDotView.image = symbolImage("circle.fill", color: .systemOrange, size: 9)
            toggleButton.image = symbolImage("stop.fill", size: 12)
            toggleButton.toolTip = "停止后台服务"
            toggleButton.isEnabled = true
        case .running, .externalAttached:
            statusDotView.image = symbolImage("circle.fill", color: .systemGreen, size: 9)
            toggleButton.image = symbolImage("stop.fill", size: 12)
            toggleButton.toolTip = "停止后台服务"
            toggleButton.isEnabled = true
        }
    }

    func showAndFocus() {
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func renderFullSnapshot() {
        let full = logBuffer.snapshot()
        let content: String
        if currentFilter.isEmpty {
            content = full
        } else {
            content = full.components(separatedBy: .newlines)
                .filter { $0.localizedCaseInsensitiveContains(self.currentFilter) }
                .joined(separator: "\n")
        }
        textView.string = ""
        appendHighlighted(content)
        textView.scrollToEndOfDocument(nil)
    }

    private func appendHighlighted(_ text: String) {
        guard !text.isEmpty else { return }
        let shouldAutoScroll = isNearBottom()
        let font = NSFont.monospacedSystemFont(ofSize: 11.5, weight: .regular)
        let attributed = NSMutableAttributedString()

        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        for (idx, lineSub) in lines.enumerated() {
            let line = String(lineSub) + (idx < lines.count - 1 ? "\n" : "")
            guard !line.isEmpty else { continue }
            let color = logColor(for: line)
            attributed.append(NSAttributedString(string: line, attributes: [
                .font: font,
                .foregroundColor: color
            ]))
        }

        textView.textStorage?.append(attributed)
        if shouldAutoScroll {
            textView.scrollToEndOfDocument(nil)
        }
    }

    private func logColor(for line: String) -> NSColor {
        if line.contains("[Bistre]") {
            return NSColor(calibratedRed: 0.85, green: 0.62, blue: 0.45, alpha: 1.0) // Warm Bistre highlight
        }
        if line.contains("::ERROR") || line.contains("Traceback") || line.contains("Exception") || line.contains("error:") {
            return NSColor(calibratedRed: 1.0, green: 0.42, blue: 0.42, alpha: 1.0)
        }
        if line.contains("::WARNING") || line.contains("WARNING -->") {
            return NSColor(calibratedRed: 1.0, green: 0.82, blue: 0.40, alpha: 1.0)
        }
        if line.contains("::INFO") {
            return NSColor(calibratedRed: 0.85, green: 0.87, blue: 0.91, alpha: 1.0)
        }
        return NSColor(calibratedRed: 0.68, green: 0.71, blue: 0.77, alpha: 1.0)
    }

    private func isNearBottom() -> Bool {
        let visibleRect = scrollView.documentVisibleRect
        let contentHeight = textView.bounds.height
        return (contentHeight - visibleRect.maxY) < 80
    }

    func controlTextDidChange(_ obj: Notification) {
        currentFilter = searchField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        renderFullSnapshot()
    }

    @objc private func handleOpenMain() { onOpenMainWindow?() }
    @objc private func handleOpenTerm() { onOpenTerminal?() }
    @objc private func handleToggle() { onToggleService?() }
    @objc private func handleRestart() { onRestartService?() }

    @objc private func handleClear() {
        logBuffer.clear()
        textView.string = ""
    }

    @objc private func handleRevealLog() {
        let url = URL(fileURLWithPath: ConfigStore.shared.logFilePath)
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }
}
