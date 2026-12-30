import BistreCore
import Cocoa

final class ConsoleWindowController: NSWindowController, NSWindowDelegate, NSSearchFieldDelegate {
    private let logBuffer: LogRingBuffer
    private var subscriptionId: UUID?

    private let textView = NSTextView()
    private let scrollView = NSScrollView()
    private let statusDotView = NSImageView()
    private let statusLabel = NSTextField(labelWithString: "")
    private let memoryLabel = NSTextField(labelWithString: "")
    private let searchField = NSSearchField()
    private let toggleButton = NSButton()
    private let openMainBtn = NSButton()
    private let openTermBtn = NSButton()
    private let restartBtn = NSButton()
    private let copyDiagBtn = NSButton()
    private let revealLogBtn = NSButton()
    private let clearBtn = NSButton()
    private var lastState: ServiceState = .idle
    private var currentFilter: String = ""
    private var isDirty: Bool = true
    private var filterDebounceWorkItem: DispatchWorkItem?
    private static let maxDisplayedCharacters = 420_000
    private static let trimTargetCharacters = 340_000

    var isPanelVisible: Bool {
        window?.isVisible == true
    }

    var onOpenMainWindow: (() -> Void)?
    var onOpenTerminal: (() -> Void)?
    var onToggleService: (() -> Void)?
    var onRestartService: (() -> Void)?
    var onCopyDiagnostics: (() -> Void)?

    init(logBuffer: LogRingBuffer) {
        self.logBuffer = logBuffer

        let panel = NonactivatingPanel(
            contentRect: NSRect(x: 0, y: 0, width: 920, height: 560),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        panel.title = L10n.t("Bistre 实时日志与控制台", "Bistre Logs & Console")
        panel.minSize = NSSize(width: 680, height: 380)
        panel.appearance = NSAppearance(named: .darkAqua)
        panel.titlebarAppearsTransparent = true
        panel.backgroundColor = NSColor(calibratedRed: 0.09, green: 0.09, blue: 0.11, alpha: 1.0)
        if let savedStr = ConfigStore.shared.savedConsoleFrame {
            let rect = NSRectFromString(savedStr)
            if rect.width >= 680 && rect.height >= 380 && Self.isRectVisibleOnAnyScreen(rect) {
                panel.setFrame(rect, display: false)
            } else if !panel.setFrameUsingName("BistreConsoleWindow") {
                panel.center()
            }
        } else if !panel.setFrameUsingName("BistreConsoleWindow") {
            panel.center()
        }

        super.init(window: panel)
        shouldCascadeWindows = false
        panel.setFrameAutosaveName("BistreConsoleWindow")
        panel.delegate = self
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

        memoryLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .regular)
        memoryLabel.textColor = .secondaryLabelColor
        memoryLabel.translatesAutoresizingMaskIntoConstraints = false

        let statusStack = NSStackView(views: [statusDotView, statusLabel, memoryLabel])
        statusStack.orientation = .horizontal
        statusStack.spacing = 6
        statusStack.alignment = .centerY
        statusStack.translatesAutoresizingMaskIntoConstraints = false

        searchField.placeholderString = L10n.t("过滤日志…", "Filter logs…")
        searchField.delegate = self
        searchField.translatesAutoresizingMaskIntoConstraints = false
        searchField.widthAnchor.constraint(equalToConstant: 170).isActive = true

        configureIconButton(openMainBtn, symbol: "macwindow", tip: L10n.t("显示主窗口", "Show Main Window"), action: #selector(handleOpenMain))
        configureIconButton(openTermBtn, symbol: "apple.terminal", tip: L10n.t("打开交互终端 (已激活 venv)", "Open Interactive Terminal (.venv)"), action: #selector(handleOpenTerm))
        configureIconButton(restartBtn, symbol: "arrow.clockwise", tip: L10n.t("重启后台服务", "Restart Backend"), action: #selector(handleRestart))
        configureIconButton(copyDiagBtn, symbol: "doc.on.clipboard", tip: L10n.t("复制诊断报告（环境信息 + 最近日志）", "Copy Diagnostics Report"), action: #selector(handleCopyDiagnostics))
        configureIconButton(revealLogBtn, symbol: "doc.text.magnifyingglass", tip: L10n.t("在访达中显示日志文件", "Reveal Log File in Finder"), action: #selector(handleRevealLog))
        configureIconButton(clearBtn, symbol: "trash", tip: L10n.t("清空控制台日志", "Clear Console Logs"), action: #selector(handleClear))

        toggleButton.bezelStyle = .texturedRounded
        toggleButton.imagePosition = .imageOnly
        toggleButton.image = symbolImage("stop.fill", size: 12)
        toggleButton.toolTip = L10n.t("停止后台服务", "Stop Backend")
        toggleButton.target = self
        toggleButton.action = #selector(handleToggle)

        let stack = NSStackView(views: [searchField, openMainBtn, openTermBtn, toggleButton, restartBtn, copyDiagBtn, revealLogBtn, clearBtn])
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

    private func configureIconButton(_ btn: NSButton, symbol: String, tip: String, action: Selector) {
        btn.bezelStyle = .texturedRounded
        btn.imagePosition = .imageOnly
        btn.image = symbolImage(symbol, size: 13)
        btn.toolTip = tip
        btn.target = self
        btn.action = action
    }

    func refreshLocalization() {
        window?.title = L10n.t("Bistre 实时日志与控制台", "Bistre Logs & Console")
        searchField.placeholderString = L10n.t("过滤日志…", "Filter logs…")
        openMainBtn.toolTip = L10n.t("显示主窗口", "Show Main Window")
        openTermBtn.toolTip = L10n.t("打开交互终端 (已激活 venv)", "Open Interactive Terminal (.venv)")
        restartBtn.toolTip = L10n.t("重启后台服务", "Restart Backend")
        copyDiagBtn.toolTip = L10n.t("复制诊断报告（环境信息 + 最近日志）", "Copy Diagnostics Report")
        revealLogBtn.toolTip = L10n.t("在访达中显示日志文件", "Reveal Log File in Finder")
        clearBtn.toolTip = L10n.t("清空控制台日志", "Clear Console Logs")
        updateState(lastState)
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
        subscriptionId = logBuffer.subscribe { [weak self] chunk in
            guard let self = self else { return }
            // Zero idle waste: skip text layout while the console panel is hidden
            guard self.isPanelVisible else {
                self.isDirty = true
                return
            }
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
        lastState = state
        statusLabel.stringValue = state.statusDescription
        switch state {
        case .idle:
            statusDotView.image = symbolImage("circle.fill", color: .tertiaryLabelColor, size: 9)
            toggleButton.image = symbolImage("play.fill", size: 12)
            toggleButton.toolTip = L10n.t("启动后台服务", "Start Backend")
            toggleButton.isEnabled = true
        case .crashed, .portConflict:
            statusDotView.image = symbolImage("circle.fill", color: .systemRed, size: 9)
            toggleButton.image = symbolImage("play.fill", size: 12)
            toggleButton.toolTip = L10n.t("重新启动后台服务", "Restart Backend")
            toggleButton.isEnabled = true
        case .stopping:
            statusDotView.image = symbolImage("circle.fill", color: .systemOrange, size: 9)
            toggleButton.image = symbolImage("hourglass", size: 12)
            toggleButton.toolTip = L10n.t("正在停止…", "Stopping…")
            toggleButton.isEnabled = false
        case .starting:
            statusDotView.image = symbolImage("circle.fill", color: .systemOrange, size: 9)
            toggleButton.image = symbolImage("stop.fill", size: 12)
            toggleButton.toolTip = L10n.t("停止后台服务", "Stop Backend")
            toggleButton.isEnabled = true
        case .running, .externalAttached:
            statusDotView.image = symbolImage("circle.fill", color: .systemGreen, size: 9)
            toggleButton.image = symbolImage("stop.fill", size: 12)
            toggleButton.toolTip = L10n.t("停止后台服务", "Stop Backend")
            toggleButton.isEnabled = true
        }
    }

    func updateMemorySummary(_ summary: String?) {
        if let summary = summary, !summary.isEmpty {
            memoryLabel.stringValue = "·  \(summary)"
            memoryLabel.isHidden = false
        } else {
            memoryLabel.stringValue = ""
            memoryLabel.isHidden = true
        }
    }

    func showAndFocus() {
        if isDirty {
            isDirty = false
            renderFullSnapshot()
        }
        window?.orderFrontRegardless()
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        persistWindowState()
        sender.orderOut(nil)
        return false
    }

    func windowDidMove(_ notification: Notification) {
        persistWindowState()
    }

    func windowDidResize(_ notification: Notification) {
        persistWindowState()
    }

    func persistWindowState() {
        guard let win = window else { return }
        let frame = win.frame
        guard frame.width >= 680 && frame.height >= 380 else { return }
        ConfigStore.shared.savedConsoleFrame = NSStringFromRect(frame)
        win.saveFrame(usingName: "BistreConsoleWindow")
    }

    private static func isRectVisibleOnAnyScreen(_ rect: NSRect) -> Bool {
        NSScreen.screens.contains { screen in
            let intersection = screen.visibleFrame.intersection(rect)
            return intersection.width >= 160 && intersection.height >= 120
        }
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

        if let storage = textView.textStorage {
            storage.append(attributed)
            trimTextStorageIfNeeded(storage)
        }
        if shouldAutoScroll {
            textView.scrollToEndOfDocument(nil)
        }
    }

    /// Keeps NSTextView memory strictly bounded during multi-day runs.
    private func trimTextStorageIfNeeded(_ storage: NSTextStorage) {
        guard storage.length > Self.maxDisplayedCharacters else { return }
        let excess = storage.length - Self.trimTargetCharacters
        let raw = storage.string as NSString
        let newlineRange = raw.range(of: "\n", options: [], range: NSRange(location: excess, length: min(4096, raw.length - excess)))
        let cutLength = (newlineRange.location != NSNotFound) ? (newlineRange.location + 1) : excess
        storage.deleteCharacters(in: NSRange(location: 0, length: min(cutLength, storage.length)))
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
        let nextFilter = searchField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        filterDebounceWorkItem?.cancel()
        let workItem = DispatchWorkItem { [weak self] in
            guard let self = self else { return }
            self.currentFilter = nextFilter
            self.isDirty = false
            self.renderFullSnapshot()
        }
        filterDebounceWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: workItem)
    }

    @objc private func handleOpenMain() { onOpenMainWindow?() }
    @objc private func handleOpenTerm() { onOpenTerminal?() }
    @objc private func handleToggle() { onToggleService?() }
    @objc private func handleRestart() { onRestartService?() }

    @objc private func handleCopyDiagnostics() {
        onCopyDiagnostics?()
        copyDiagBtn.image = symbolImage("checkmark", color: .systemGreen, size: 13)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
            self?.copyDiagBtn.image = self?.symbolImage("doc.on.clipboard", size: 13)
        }
    }

    @objc private func handleClear() {
        logBuffer.clear()
        textView.string = ""
    }

    @objc private func handleRevealLog() {
        let url = URL(fileURLWithPath: ConfigStore.shared.logFilePath)
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }
}
