import BistreCore
import Cocoa

/// Adaptive rounded pill that updates its CALayer background color on dark/light appearance
/// changes and supports click-to-copy with subtle hover feedback.
private final class AdaptiveVersionPill: NSView {
    private let label = NSTextField(labelWithString: "")
    private var isHovered = false
    private var trackingArea: NSTrackingArea?
    var onClick: (() -> Void)?

    var text: String {
        get { label.stringValue }
        set { label.stringValue = newValue }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 10

        label.font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        label.textColor = .secondaryLabelColor
        label.alignment = .center
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)

        NSLayoutConstraint.activate([
            label.topAnchor.constraint(equalTo: topAnchor, constant: 2.5),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -2.5),
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 9),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -9)
        ])

        let click = NSClickGestureRecognizer(target: self, action: #selector(handleClick))
        addGestureRecognizer(click)
        updateFillColor()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingArea {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .pointingHand)
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        updateFillColor()
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        updateFillColor()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateFillColor()
    }

    private func updateFillColor() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let alpha: CGFloat = isHovered ? 0.13 : 0.075
            layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(alpha).cgColor
        }
    }

    @objc private func handleClick() {
        onClick?()
    }
}

/// Native macOS whitespace / Sparkle-inspired "About Bistre" panel.
/// Lazily constructed on demand and uses NonactivatingPanel so it never pulls
/// the background main window forward when opened from the menu bar.
final class AboutWindowController: NSWindowController, NSWindowDelegate {
    private static let repoURL = URL(string: "https://github.com/pot-oie/bistre")!

    private let iconView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "Bistre")
    private let versionPill = AdaptiveVersionPill()
    private let taglineLabel = NSTextField(wrappingLabelWithString: "")

    private let statusKeyLabel = NSTextField(labelWithString: "")
    private let statusValueLabel = NSTextField(labelWithString: "")
    private let serverKeyLabel = NSTextField(labelWithString: "")
    private let serverValueButton = NSButton(title: "", target: nil, action: nil)
    private let hotkeyKeyLabel = NSTextField(labelWithString: "")
    private let hotkeyValueLabel = NSTextField(labelWithString: "⌃⌥I")

    private let updateButton = NSButton(title: "", target: nil, action: nil)
    private let githubButton = NSButton(title: "GitHub", target: nil, action: nil)
    private let copyrightLabel = NSTextField(labelWithString: "")

    private var versionResetWorkItem: DispatchWorkItem?
    private var serverResetWorkItem: DispatchWorkItem?
    private var currentServerURL: String = ""
    private var isCheckingUpdates = false

    /// Called when the user clicks "Check Updates…"; invoke the completion handler once done.
    var onCheckUpdates: ((@escaping () -> Void) -> Void)?

    static var appVersionString: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "dev"
    }

    static var diagnosticVersionSummary: String {
        let os = ProcessInfo.processInfo.operatingSystemVersion
        #if arch(arm64)
        let arch = "arm64"
        #else
        let arch = "x86_64"
        #endif
        return "Bistre \(appVersionString) (macOS \(os.majorVersion).\(os.minorVersion).\(os.patchVersion), \(arch))"
    }

    init() {
        let panel = NonactivatingPanel(
            contentRect: NSRect(x: 0, y: 0, width: 340, height: 372),
            styleMask: [.titled, .closable, .fullSizeContentView, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.isMovableByWindowBackground = true
        panel.isReleasedWhenClosed = false
        panel.standardWindowButton(.miniaturizeButton)?.isHidden = true
        panel.standardWindowButton(.zoomButton)?.isHidden = true
        panel.center()

        super.init(window: panel)
        panel.delegate = self
        setupUI()
        refreshLocalization()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setupUI() {
        guard let contentView = window?.contentView else { return }

        let bgView = NSVisualEffectView()
        bgView.material = .popover
        bgView.blendingMode = .behindWindow
        bgView.state = .active
        bgView.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(bgView)

        iconView.image = NSApp.applicationIconImage
        iconView.imageScaling = .scaleProportionallyUpOrDown
        iconView.translatesAutoresizingMaskIntoConstraints = false

        titleLabel.font = NSFont.systemFont(ofSize: 20, weight: .semibold)
        titleLabel.textColor = .labelColor
        titleLabel.alignment = .center
        titleLabel.translatesAutoresizingMaskIntoConstraints = false

        versionPill.text = "v\(Self.appVersionString)"
        versionPill.translatesAutoresizingMaskIntoConstraints = false
        versionPill.onClick = { [weak self] in self?.copyVersionSummary() }

        taglineLabel.font = NSFont.systemFont(ofSize: 12.5, weight: .regular)
        taglineLabel.textColor = .secondaryLabelColor
        taglineLabel.alignment = .center
        taglineLabel.translatesAutoresizingMaskIntoConstraints = false

        let topDivider = NSBox()
        topDivider.boxType = .separator
        topDivider.translatesAutoresizingMaskIntoConstraints = false

        serverValueButton.isBordered = false
        serverValueButton.font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        serverValueButton.contentTintColor = .labelColor
        serverValueButton.alignment = .right
        serverValueButton.target = self
        serverValueButton.action = #selector(handleCopyServerURL)

        let infoStack = NSStackView(views: [
            makeInfoRow(key: statusKeyLabel, valueView: configureValueLabel(statusValueLabel)),
            makeInfoRow(key: serverKeyLabel, valueView: serverValueButton),
            makeInfoRow(key: hotkeyKeyLabel, valueView: configureValueLabel(hotkeyValueLabel))
        ])
        infoStack.orientation = .vertical
        infoStack.spacing = 8
        infoStack.alignment = .leading
        infoStack.translatesAutoresizingMaskIntoConstraints = false

        let bottomDivider = NSBox()
        bottomDivider.boxType = .separator
        bottomDivider.translatesAutoresizingMaskIntoConstraints = false

        updateButton.bezelStyle = .rounded
        updateButton.controlSize = .regular
        updateButton.target = self
        updateButton.action = #selector(handleCheckUpdates)

        githubButton.bezelStyle = .rounded
        githubButton.controlSize = .regular
        githubButton.target = self
        githubButton.action = #selector(handleOpenGitHub)

        let buttonStack = NSStackView(views: [updateButton, githubButton])
        buttonStack.orientation = .horizontal
        buttonStack.spacing = 10
        buttonStack.distribution = .fillEqually
        buttonStack.translatesAutoresizingMaskIntoConstraints = false

        copyrightLabel.font = NSFont.systemFont(ofSize: 10.5, weight: .regular)
        copyrightLabel.textColor = .tertiaryLabelColor
        copyrightLabel.alignment = .center
        copyrightLabel.translatesAutoresizingMaskIntoConstraints = false

        for sub in [iconView, titleLabel, versionPill, taglineLabel, topDivider, infoStack, bottomDivider, buttonStack, copyrightLabel] {
            bgView.addSubview(sub)
        }

        NSLayoutConstraint.activate([
            bgView.topAnchor.constraint(equalTo: contentView.topAnchor),
            bgView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            bgView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            bgView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),

            iconView.topAnchor.constraint(equalTo: bgView.topAnchor, constant: 32),
            iconView.centerXAnchor.constraint(equalTo: bgView.centerXAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 72),
            iconView.heightAnchor.constraint(equalToConstant: 72),

            titleLabel.topAnchor.constraint(equalTo: iconView.bottomAnchor, constant: 12),
            titleLabel.centerXAnchor.constraint(equalTo: bgView.centerXAnchor),

            versionPill.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 6),
            versionPill.centerXAnchor.constraint(equalTo: bgView.centerXAnchor),

            taglineLabel.topAnchor.constraint(equalTo: versionPill.bottomAnchor, constant: 10),
            taglineLabel.leadingAnchor.constraint(equalTo: bgView.leadingAnchor, constant: 28),
            taglineLabel.trailingAnchor.constraint(equalTo: bgView.trailingAnchor, constant: -28),

            topDivider.topAnchor.constraint(equalTo: taglineLabel.bottomAnchor, constant: 18),
            topDivider.leadingAnchor.constraint(equalTo: bgView.leadingAnchor, constant: 28),
            topDivider.trailingAnchor.constraint(equalTo: bgView.trailingAnchor, constant: -28),

            infoStack.topAnchor.constraint(equalTo: topDivider.bottomAnchor, constant: 14),
            infoStack.leadingAnchor.constraint(equalTo: bgView.leadingAnchor, constant: 28),
            infoStack.trailingAnchor.constraint(equalTo: bgView.trailingAnchor, constant: -28),

            bottomDivider.topAnchor.constraint(equalTo: infoStack.bottomAnchor, constant: 14),
            bottomDivider.leadingAnchor.constraint(equalTo: bgView.leadingAnchor, constant: 28),
            bottomDivider.trailingAnchor.constraint(equalTo: bgView.trailingAnchor, constant: -28),

            buttonStack.topAnchor.constraint(equalTo: bottomDivider.bottomAnchor, constant: 16),
            buttonStack.leadingAnchor.constraint(equalTo: bgView.leadingAnchor, constant: 28),
            buttonStack.trailingAnchor.constraint(equalTo: bgView.trailingAnchor, constant: -28),

            copyrightLabel.topAnchor.constraint(equalTo: buttonStack.bottomAnchor, constant: 14),
            copyrightLabel.centerXAnchor.constraint(equalTo: bgView.centerXAnchor),
            copyrightLabel.bottomAnchor.constraint(equalTo: bgView.bottomAnchor, constant: -16)
        ])
    }

    private func configureValueLabel(_ label: NSTextField) -> NSTextField {
        label.font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        label.textColor = .labelColor
        label.alignment = .right
        label.lineBreakMode = .byTruncatingMiddle
        return label
    }

    private func makeInfoRow(key: NSTextField, valueView: NSView) -> NSStackView {
        key.font = NSFont.systemFont(ofSize: 12, weight: .regular)
        key.textColor = .secondaryLabelColor
        key.setContentHuggingPriority(.required, for: .horizontal)

        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)

        let row = NSStackView(views: [key, spacer, valueView])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 8
        row.translatesAutoresizingMaskIntoConstraints = false
        row.widthAnchor.constraint(equalToConstant: 284).isActive = true
        return row
    }

    func refreshLocalization() {
        versionPill.toolTip = L10n.t("点击复制版本与系统信息", "Click to copy version & system info")
        serverValueButton.toolTip = L10n.t("点击复制服务地址", "Click to copy server URL")
        taglineLabel.stringValue = L10n.t(
            "InvokeAI 的轻量级原生 macOS 启动器与桌面壳",
            "Lightweight native macOS launcher & desktop shell for InvokeAI"
        )
        statusKeyLabel.stringValue = L10n.t("服务状态", "Status")
        serverKeyLabel.stringValue = L10n.t("服务地址", "Server")
        hotkeyKeyLabel.stringValue = L10n.t("全局热键", "Global Hotkey")
        updateButton.title = isCheckingUpdates
            ? L10n.t("检查中…", "Checking…")
            : L10n.t("检查更新…", "Check Updates…")
        copyrightLabel.stringValue = L10n.t(
            "非官方开源社区客户端 · MIT License",
            "Unofficial Open-Source Client · MIT License"
        )
    }

    func show(serviceState: ServiceState) {
        refreshLocalization()
        versionResetWorkItem?.cancel()
        serverResetWorkItem?.cancel()
        versionPill.text = "v\(Self.appVersionString)"
        statusValueLabel.stringValue = serviceState.statusDescription
        currentServerURL = ConfigStore.shared.baseURLString
        serverValueButton.title = currentServerURL
        window?.center()
        window?.orderFrontRegardless()
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        sender.orderOut(nil)
        return false
    }

    private func copyVersionSummary() {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(Self.diagnosticVersionSummary, forType: .string)

        versionPill.text = L10n.t("已复制", "Copied")
        versionResetWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.versionPill.text = "v\(Self.appVersionString)"
        }
        versionResetWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2, execute: work)
    }

    @objc private func handleCopyServerURL() {
        guard !currentServerURL.isEmpty else { return }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(currentServerURL, forType: .string)

        serverValueButton.title = L10n.t("已复制", "Copied")
        serverResetWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self = self else { return }
            self.serverValueButton.title = self.currentServerURL
        }
        serverResetWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2, execute: work)
    }

    @objc private func handleCheckUpdates() {
        guard !isCheckingUpdates else { return }
        isCheckingUpdates = true
        updateButton.isEnabled = false
        updateButton.title = L10n.t("检查中…", "Checking…")

        onCheckUpdates? { [weak self] in
            guard let self = self else { return }
            self.isCheckingUpdates = false
            self.updateButton.isEnabled = true
            self.updateButton.title = L10n.t("检查更新…", "Check Updates…")
        }
    }

    @objc private func handleOpenGitHub() {
        NSWorkspace.shared.open(Self.repoURL)
    }
}
