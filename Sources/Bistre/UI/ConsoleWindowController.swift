import BistreCore
import Cocoa

private enum ConsoleLogLevelFilter: Int {
    case all = 0
    case warningsAndErrors = 1
    case errorsOnly = 2

    func matches(_ line: String) -> Bool {
        switch self {
        case .all:
            return true
        case .warningsAndErrors:
            return Self.isError(line) || Self.isWarning(line)
        case .errorsOnly:
            return Self.isError(line)
        }
    }

    static func isError(_ line: String) -> Bool {
        line.contains("::ERROR") || line.contains("Traceback") || line.contains("Exception") || line.contains("error:")
    }

    static func isWarning(_ line: String) -> Bool {
        line.contains("::WARNING") || line.contains("WARNING -->")
    }
}

final class ConsoleWindowController: NSWindowController, NSWindowDelegate, NSSearchFieldDelegate {
    private let logBuffer: LogRingBuffer
    private var subscriptionId: UUID?

    private let textView = NSTextView()
    private let scrollView = NSScrollView()
    private let statusDotView = NSImageView()
    private let statusLabel = NSTextField(labelWithString: "")
    private let memoryLabel = NSTextField(labelWithString: "")
    private let levelControl = NSSegmentedControl()
    private let searchField = NSSearchField()
    private let toggleButton = NSButton()
    private let restartBtn = NSButton()
    private let clearBtn = NSButton()
    private let moreBtn = NSButton()
    private let moreMenu = NSMenu()
    private let jumpToBottomBtn = NSButton()

    private var lastState: ServiceState = .idle
    private var currentFilter: String = ""
    private var levelFilter: ConsoleLogLevelFilter = .all
    private var cursor: UInt64?
    private var refreshInFlight = false
    private var refreshPending = false
    private var revision: UInt64 = 0
    private let refreshSignal = DispatchSource.makeUserDataAddSource(queue: .main)
    private var filterDebounceWorkItem: DispatchWorkItem?
    private var keyMonitor: Any?

    private static let maxDisplayedCharacters = 420_000
    private static let trimTargetCharacters = 340_000
    private static let logFont = NSFont.monospacedSystemFont(ofSize: 11.5, weight: .regular)
    private static let logParagraphStyle: NSParagraphStyle = {
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 2.5
        return style
    }()

    var isPanelVisible: Bool {
        window?.isVisible == true && window?.isMiniaturized == false && window?.occlusionState.contains(.visible) == true
    }

    var onBecameVisible: (() -> Void)?
    var onOpenMainWindow: (() -> Void)?
    var onOpenTerminal: (() -> Void)?
    var onToggleService: (() -> Void)?
    var onRestartService: (() -> Void)?
    var onCopyDiagnostics: (() -> Void)?

    init(logBuffer: LogRingBuffer) {
        self.logBuffer = logBuffer

        let panel = NonactivatingPanel(
            contentRect: NSRect(x: 0, y: 0, width: 920, height: 560),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        panel.title = L10n.t("Bistre 日志与控制台", "Bistre Logs & Console")
        panel.titleVisibility = .hidden
        panel.minSize = NSSize(width: 680, height: 380)
        panel.appearance = NSAppearance(named: .darkAqua)
        panel.titlebarAppearsTransparent = true
        panel.backgroundColor = NSColor(srgbRed: 0.105, green: 0.100, blue: 0.108, alpha: 1.0)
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
        installShortcuts()
        refreshSignal.setEventHandler { [weak self] in self?.renderChanges() }
        refreshSignal.resume()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        refreshSignal.cancel()
        if let id = subscriptionId {
            logBuffer.unsubscribe(id)
        }
        if let monitor = keyMonitor {
            NSEvent.removeMonitor(monitor)
        }
        NotificationCenter.default.removeObserver(self)
    }

    private func setupUI() {
        guard let contentView = window?.contentView else { return }

        let topBar = NSView()
        topBar.translatesAutoresizingMaskIntoConstraints = false

        statusDotView.translatesAutoresizingMaskIntoConstraints = false
        statusDotView.image = symbolImage("circle.fill", color: .tertiaryLabelColor, size: 9)
        statusDotView.setContentHuggingPriority(.required, for: .horizontal)

        statusLabel.font = NSFont.systemFont(ofSize: 12.5, weight: .medium)
        statusLabel.textColor = .labelColor
        statusLabel.lineBreakMode = .byTruncatingTail
        statusLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        statusLabel.translatesAutoresizingMaskIntoConstraints = false

        memoryLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .regular)
        memoryLabel.textColor = .secondaryLabelColor
        memoryLabel.lineBreakMode = .byTruncatingTail
        memoryLabel.setContentCompressionResistancePriority(.fittingSizeCompression, for: .horizontal)
        memoryLabel.translatesAutoresizingMaskIntoConstraints = false

        let statusStack = NSStackView(views: [statusDotView, statusLabel, memoryLabel])
        statusStack.orientation = .horizontal
        statusStack.spacing = 6
        statusStack.alignment = .centerY
        statusStack.translatesAutoresizingMaskIntoConstraints = false

        levelControl.segmentCount = 3
        levelControl.segmentStyle = .rounded
        levelControl.controlSize = .small
        levelControl.trackingMode = .selectOne
        levelControl.selectedSegment = 0
        levelControl.selectedSegmentBezelColor = NSColor(srgbRed: 0.710, green: 0.427, blue: 0.239, alpha: 1.0)
        levelControl.target = self
        levelControl.action = #selector(handleLevelFilterChanged)
        levelControl.setContentHuggingPriority(.required, for: .horizontal)
        levelControl.translatesAutoresizingMaskIntoConstraints = false

        searchField.placeholderString = L10n.t("过滤日志… (⌘F)", "Filter logs… (⌘F)")
        searchField.controlSize = .small
        searchField.delegate = self
        searchField.translatesAutoresizingMaskIntoConstraints = false
        searchField.widthAnchor.constraint(equalToConstant: 155).isActive = true

        toggleButton.bezelStyle = .texturedRounded
        toggleButton.imagePosition = .imageOnly
        toggleButton.image = symbolImage("stop.fill", size: 12)
        toggleButton.toolTip = L10n.t("停止 InvokeAI", "Stop InvokeAI")
        toggleButton.target = self
        toggleButton.action = #selector(handleToggle)

        configureIconButton(restartBtn, symbol: "arrow.clockwise", tip: L10n.t("重启 InvokeAI", "Restart InvokeAI"), action: #selector(handleRestart))
        configureIconButton(clearBtn, symbol: "trash", tip: L10n.t("清空控制台日志 (⌘K)", "Clear Console Logs (⌘K)"), action: #selector(handleClear))
        configureIconButton(moreBtn, symbol: "ellipsis.circle", tip: L10n.t("更多操作", "More Actions"), action: #selector(handleShowMoreMenu))

        let controlsStack = NSStackView(views: [levelControl, searchField, toggleButton, restartBtn, clearBtn, moreBtn])
        controlsStack.orientation = .horizontal
        controlsStack.spacing = 6
        controlsStack.alignment = .centerY
        controlsStack.setContentHuggingPriority(.required, for: .horizontal)
        controlsStack.translatesAutoresizingMaskIntoConstraints = false

        topBar.addSubview(statusStack)
        topBar.addSubview(controlsStack)

        let separator = NSBox()
        separator.boxType = .separator
        separator.translatesAutoresizingMaskIntoConstraints = false

        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.borderType = .noBorder
        scrollView.drawsBackground = true
        scrollView.backgroundColor = NSColor(srgbRed: 0.085, green: 0.082, blue: 0.090, alpha: 1.0)
        scrollView.contentView.postsBoundsChangedNotifications = true
        scrollView.translatesAutoresizingMaskIntoConstraints = false

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleScrollBoundsChanged),
            name: NSView.boundsDidChangeNotification,
            object: scrollView.contentView
        )

        textView.isEditable = false
        textView.isSelectable = true
        textView.backgroundColor = NSColor(srgbRed: 0.085, green: 0.082, blue: 0.090, alpha: 1.0)
        textView.textColor = NSColor(calibratedWhite: 0.88, alpha: 1.0)
        textView.font = Self.logFont
        textView.textContainerInset = NSSize(width: 14, height: 12)
        textView.autoresizingMask = [.width]
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.textContainer?.widthTracksTextView = true

        scrollView.documentView = textView

        // Floating pill button shown only when scrolled up away from the latest logs
        jumpToBottomBtn.wantsLayer = true
        jumpToBottomBtn.isBordered = false
        jumpToBottomBtn.font = NSFont.systemFont(ofSize: 11.5, weight: .medium)
        jumpToBottomBtn.contentTintColor = .white
        jumpToBottomBtn.layer?.cornerRadius = 13
        jumpToBottomBtn.layer?.backgroundColor = NSColor(srgbRed: 0.71, green: 0.43, blue: 0.24, alpha: 0.92).cgColor
        jumpToBottomBtn.target = self
        jumpToBottomBtn.action = #selector(handleJumpToBottom)
        jumpToBottomBtn.isHidden = true
        jumpToBottomBtn.translatesAutoresizingMaskIntoConstraints = false

        contentView.addSubview(topBar)
        contentView.addSubview(separator)
        contentView.addSubview(scrollView)
        contentView.addSubview(jumpToBottomBtn)

        NSLayoutConstraint.activate([
            topBar.topAnchor.constraint(equalTo: contentView.topAnchor),
            topBar.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            topBar.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            topBar.heightAnchor.constraint(equalToConstant: 42),

            statusStack.leadingAnchor.constraint(equalTo: topBar.leadingAnchor, constant: 96),
            statusStack.centerYAnchor.constraint(equalTo: topBar.centerYAnchor),
            statusStack.trailingAnchor.constraint(lessThanOrEqualTo: controlsStack.leadingAnchor, constant: -12),

            controlsStack.trailingAnchor.constraint(equalTo: topBar.trailingAnchor, constant: -14),
            controlsStack.centerYAnchor.constraint(equalTo: topBar.centerYAnchor),

            separator.topAnchor.constraint(equalTo: topBar.bottomAnchor),
            separator.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            separator.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),

            scrollView.topAnchor.constraint(equalTo: separator.bottomAnchor),
            scrollView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),

            jumpToBottomBtn.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -18),
            jumpToBottomBtn.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -16),
            jumpToBottomBtn.heightAnchor.constraint(equalToConstant: 26),
            jumpToBottomBtn.widthAnchor.constraint(greaterThanOrEqualToConstant: 92)
        ])

        refreshLocalization()
    }

    private func installShortcuts() {
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self = self,
                  let win = self.window,
                  win.isKeyWindow else { return event }
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            guard flags == .command, let chars = event.charactersIgnoringModifiers?.lowercased() else {
                return event
            }
            if chars == "f" {
                win.makeFirstResponder(self.searchField)
                return nil
            }
            if chars == "k" {
                self.handleClear()
                return nil
            }
            return event
        }
    }

    private func configureIconButton(_ btn: NSButton, symbol: String, tip: String, action: Selector) {
        btn.bezelStyle = .texturedRounded
        btn.imagePosition = .imageOnly
        btn.image = symbolImage(symbol, size: 13)
        btn.toolTip = tip
        btn.target = self
        btn.action = action
    }

    private func rebuildMoreMenu() {
        moreMenu.removeAllItems()
        if !isDevPreview {
            let copyDiag = NSMenuItem(title: L10n.t("复制诊断报告", "Copy Diagnostics Report"), action: #selector(handleCopyDiagnostics), keyEquivalent: "")
            copyDiag.target = self
            moreMenu.addItem(copyDiag)

            let revealLog = NSMenuItem(title: L10n.t("在访达中显示日志文件", "Reveal Log File in Finder"), action: #selector(handleRevealLog), keyEquivalent: "")
            revealLog.target = self
            moreMenu.addItem(revealLog)

            moreMenu.addItem(.separator())

            let openTerm = NSMenuItem(title: L10n.t("打开交互终端 (.venv)", "Open Interactive Terminal (.venv)"), action: #selector(handleOpenTerm), keyEquivalent: "")
            openTerm.target = self
            moreMenu.addItem(openTerm)
            moreMenu.addItem(.separator())
        }

        let openMain = NSMenuItem(title: L10n.t("显示主窗口", "Show Main Window"), action: #selector(handleOpenMain), keyEquivalent: "")
        openMain.target = self
        moreMenu.addItem(openMain)
    }

    func refreshLocalization() {
        window?.title = L10n.t("Bistre 日志与控制台", "Bistre Logs & Console")
        levelControl.setLabel(L10n.t("全部", "All"), forSegment: 0)
        levelControl.setLabel(L10n.t("警告+", "Warn+"), forSegment: 1)
        levelControl.setLabel(L10n.t("错误", "Error"), forSegment: 2)
        searchField.placeholderString = L10n.t("过滤日志… (⌘F)", "Filter logs… (⌘F)")
        restartBtn.toolTip = L10n.t("重启 InvokeAI", "Restart InvokeAI")
        clearBtn.toolTip = L10n.t("清空控制台日志 (⌘K)", "Clear Console Logs (⌘K)")
        moreBtn.toolTip = L10n.t("更多操作", "More Actions")
        jumpToBottomBtn.title = L10n.t("  跳至最新 ↓  ", "  Latest ↓  ")
        rebuildMoreMenu()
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

    func windowDidChangeOcclusionState(_ notification: Notification) {
        if isPanelVisible { beginUpdates() } else { endUpdates() }
    }

    private func beginUpdates() {
        guard subscriptionId == nil else { return }
        onBecameVisible?()
        subscriptionId = logBuffer.subscribe { [refreshSignal] _ in refreshSignal.add(data: 1) }
        renderChanges()
    }

    private func endUpdates() {
        if let id = subscriptionId { logBuffer.unsubscribe(id) }
        subscriptionId = nil
        revision &+= 1
    }

    private static func filterText(_ text: String, currentFilter: String, levelFilter: ConsoleLogLevelFilter) -> String {
        if currentFilter.isEmpty && levelFilter == .all {
            return text
        }
        let matched = text.components(separatedBy: .newlines).filter { line in
            guard !line.isEmpty else { return false }
            if !levelFilter.matches(line) { return false }
            if !currentFilter.isEmpty && !line.localizedCaseInsensitiveContains(currentFilter) {
                return false
            }
            return true
        }
        return matched.isEmpty ? "" : matched.joined(separator: "\n") + "\n"
    }

    func updateState(_ state: ServiceState) {
        lastState = state
        if isDevPreview {
            statusLabel.stringValue = L10n.t("Bistre Dev · 离线预览", "Bistre Dev · Offline Preview")
            restartBtn.isEnabled = false
            toggleButton.image = symbolImage("play.fill", size: 12)
            toggleButton.toolTip = L10n.t("预览启动页", "Preview Startup")
            return
        }
        statusLabel.stringValue = state.statusDescription
        switch state {
        case .idle:
            statusDotView.image = symbolImage("circle.fill", color: .tertiaryLabelColor, size: 9)
            toggleButton.image = symbolImage("play.fill", size: 12)
            toggleButton.toolTip = L10n.t("启动 InvokeAI", "Start InvokeAI")
            toggleButton.isEnabled = true
        case .crashed, .portConflict:
            statusDotView.image = symbolImage("circle.fill", color: .systemRed, size: 9)
            toggleButton.image = symbolImage("play.fill", size: 12)
            toggleButton.toolTip = L10n.t("重启 InvokeAI", "Restart InvokeAI")
            toggleButton.isEnabled = true
        case .stopping:
            statusDotView.image = symbolImage("circle.fill", color: .systemOrange, size: 9)
            toggleButton.image = symbolImage("hourglass", size: 12)
            toggleButton.toolTip = L10n.t("正在停止…", "Stopping…")
            toggleButton.isEnabled = false
        case .starting:
            statusDotView.image = symbolImage("circle.fill", color: .systemOrange, size: 9)
            toggleButton.image = symbolImage("stop.fill", size: 12)
            toggleButton.toolTip = L10n.t("停止 InvokeAI", "Stop InvokeAI")
            toggleButton.isEnabled = true
        case .running, .externalAttached:
            statusDotView.image = symbolImage("circle.fill", color: .systemGreen, size: 9)
            toggleButton.image = symbolImage("stop.fill", size: 12)
            toggleButton.toolTip = L10n.t("停止 InvokeAI", "Stop InvokeAI")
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
        window?.orderFrontRegardless()
        if isPanelVisible { beginUpdates() }
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        persistWindowState()
        endUpdates()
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
        revision &+= 1
        cursor = nil
        renderChanges()
    }

    private func renderChanges() {
        guard isPanelVisible else { return }
        guard !refreshInFlight else { refreshPending = true; return }
        refreshInFlight = true
        let ticket = revision
        DispatchQueue.global(qos: .utility).async { [weak self, logBuffer, cursor, currentFilter, levelFilter] in
            let batch = logBuffer.read(after: cursor)
            let text = Self.filterText(batch.text, currentFilter: currentFilter, levelFilter: levelFilter)
            let visible = String(text.suffix(Self.maxDisplayedCharacters))
            DispatchQueue.main.async {
                guard let self else { return }
                self.refreshInFlight = false
                if self.isPanelVisible, self.revision == ticket {
                    if batch.reset { self.textView.string = "" }
                    self.cursor = batch.cursor
                    self.appendHighlighted(visible)
                    if batch.reset { self.textView.scrollToEndOfDocument(nil) }
                }
                if self.refreshPending {
                    self.refreshPending = false
                    self.renderChanges()
                }
            }
        }
    }

    private func appendHighlighted(_ text: String) {
        guard !text.isEmpty else { return }
        let shouldAutoScroll = isNearBottom()
        let attributed = NSMutableAttributedString()

        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        for (idx, lineSub) in lines.enumerated() {
            let line = String(lineSub) + (idx < lines.count - 1 ? "\n" : "")
            guard !line.isEmpty else { continue }
            let color = logColor(for: line)
            attributed.append(NSAttributedString(string: line, attributes: [
                .font: Self.logFont,
                .foregroundColor: color,
                .paragraphStyle: Self.logParagraphStyle
            ]))
        }

        if let storage = textView.textStorage {
            storage.beginEditing()
            storage.append(attributed)
            trimTextStorageIfNeeded(storage)
            storage.endEditing()
        }
        if shouldAutoScroll {
            textView.scrollToEndOfDocument(nil)
        }
        updateJumpButtonVisibility()
    }

    /// Keeps NSTextView memory strictly bounded during multi-day runs.
    private func trimTextStorageIfNeeded(_ storage: NSTextStorage) {
        guard storage.length > Self.maxDisplayedCharacters else { return }
        let excess = storage.length - Self.trimTargetCharacters
        let raw = storage.string as NSString
        let newlineRange = raw.range(of: "\n", options: [], range: NSRange(location: excess, length: min(4096, raw.length - excess)))
        let cutLength = newlineRange.location != NSNotFound ? newlineRange.location + 1 : raw.rangeOfComposedCharacterSequence(at: excess).location
        storage.deleteCharacters(in: NSRange(location: 0, length: min(cutLength, storage.length)))
    }

    private func logColor(for line: String) -> NSColor {
        if line.contains("[Bistre]") {
            return NSColor(calibratedRed: 0.85, green: 0.62, blue: 0.45, alpha: 1.0)
        }
        if ConsoleLogLevelFilter.isError(line) {
            return NSColor(calibratedRed: 1.0, green: 0.42, blue: 0.42, alpha: 1.0)
        }
        if ConsoleLogLevelFilter.isWarning(line) {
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

    private func updateJumpButtonVisibility() {
        let hasScrollableContent = textView.bounds.height > scrollView.contentView.bounds.height + 120
        jumpToBottomBtn.isHidden = !hasScrollableContent || isNearBottom()
    }

    @objc private func handleScrollBoundsChanged() {
        updateJumpButtonVisibility()
    }

    @objc private func handleJumpToBottom() {
        textView.scrollToEndOfDocument(nil)
        jumpToBottomBtn.isHidden = true
    }

    @objc private func handleLevelFilterChanged() {
        levelFilter = ConsoleLogLevelFilter(rawValue: levelControl.selectedSegment) ?? .all
        renderFullSnapshot()
    }

    func controlTextDidChange(_ obj: Notification) {
        let nextFilter = searchField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        filterDebounceWorkItem?.cancel()
        let workItem = DispatchWorkItem { [weak self] in
            guard let self = self else { return }
            self.currentFilter = nextFilter
            self.renderFullSnapshot()
        }
        filterDebounceWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: workItem)
    }

    @objc private func handleShowMoreMenu() {
        let origin = NSPoint(x: 0, y: moreBtn.bounds.height + 4)
        moreMenu.popUp(positioning: nil, at: origin, in: moreBtn)
    }

    @objc private func handleOpenMain() { onOpenMainWindow?() }
    @objc private func handleOpenTerm() { onOpenTerminal?() }
    @objc private func handleToggle() { onToggleService?() }
    @objc private func handleRestart() { onRestartService?() }

    @objc private func handleCopyDiagnostics() {
        onCopyDiagnostics?()
        moreBtn.image = symbolImage("checkmark", color: .systemGreen, size: 13)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
            self?.moreBtn.image = self?.symbolImage("ellipsis.circle", size: 13)
        }
    }

    @objc private func handleClear() {
        revision &+= 1
        cursor = nil
        logBuffer.clear()
        textView.string = ""
        jumpToBottomBtn.isHidden = true
    }

    @objc private func handleRevealLog() {
        let url = URL(fileURLWithPath: ConfigStore.shared.logFilePath)
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }
}
