import BistreCore
import Cocoa

/// Sparkle / Native macOS Whitespace-style modal panel for first-run `multiuser` mode choice
/// (following `docs/DESIGN.md`), keeping `AppCoordinator` concise and focused.
enum MultiuserPromptFlow {
    fileprivate static let bistreInk = NSColor(srgbRed: 0.710, green: 0.427, blue: 0.239, alpha: 1.0) // #b56d3d

    /// Checks `invokeai.yaml` before launching InvokeAI.
    /// If `multiuser` is not explicitly set and the user hasn't dismissed the prompt,
    /// presents a native whitespace chooser (recommending `multiuser: false` for local single-user).
    static func promptIfNeededBeforeStart(invokeRoot: String, allowLANAccess: Bool) {
        let cfg = ConfigStore.shared
        guard !cfg.didDismissMultiuserPrompt else { return }

        let content = InvokeYamlConfig.readContent(invokeRoot: invokeRoot)
        guard !InvokeYamlConfig.hasExplicitKey(in: content, key: "multiuser") else { return }

        guard let result = presentChooserPanel(allowLANAccess: allowLANAccess) else {
            return
        }
        if result.dontAskAgain {
            cfg.didDismissMultiuserPrompt = true
        }
        try? InvokeYamlConfig.setSingleValue(
            result.useMultiuser ? "true" : "false",
            forKey: "multiuser",
            invokeRoot: invokeRoot
        )
    }

    /// Shows a concise safety notice when LAN access is enabled alongside `multiuser: false`.
    static func warnIfLANWithSingleUser(invokeRoot: String) {
        let content = InvokeYamlConfig.readContent(invokeRoot: invokeRoot)
        let values = InvokeYamlConfig.parseTopLevelValues(from: content)
        guard values["multiuser"] == "false" else { return }

        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = L10n.t("局域网访问安全提示", "LAN Access Security Notice")
        alert.informativeText = L10n.t(
            "你已开启「允许局域网访问 (0.0.0.0)」，同时 invokeai.yaml 中 multiuser 为 false。同一局域网下的其他设备无需登录即可访问 InvokeAI。\n如在公共网络中使用，建议前往「引擎配置」开启多用户模式。",
            "LAN access (0.0.0.0) is enabled while multiuser is set to false in invokeai.yaml. Devices on the same network can access InvokeAI without logging in.\nConsider enabling multiuser mode in Engine Config on shared networks."
        )
        alert.addButton(withTitle: L10n.t("知道了", "OK"))
        alert.runModal()
    }

    struct ChoiceResult {
        let useMultiuser: Bool
        let dontAskAgain: Bool
    }

    /// Exposed internally so previews can render the exact panel layout off-screen.
    static func makeChooserPanel(
        allowLANAccess: Bool,
        onChoice: ((ChoiceResult) -> Void)? = nil
    ) -> NSPanel {
        let panel = NonactivatingPanel(
            contentRect: NSRect(x: 0, y: 0, width: 416, height: 368),
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.isMovableByWindowBackground = true
        panel.standardWindowButton(.miniaturizeButton)?.isHidden = true
        panel.standardWindowButton(.zoomButton)?.isHidden = true
        panel.center()

        guard let contentView = panel.contentView else { return panel }

        let bg = NSVisualEffectView()
        bg.material = .popover
        bg.blendingMode = .behindWindow
        bg.state = .followsWindowActiveState
        bg.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(bg)

        let iconView = NSImageView()
        iconView.image = NSApp.applicationIconImage
        iconView.imageScaling = .scaleProportionallyUpOrDown
        iconView.translatesAutoresizingMaskIntoConstraints = false

        let titleLabel = NSTextField(labelWithString: L10n.t(
            "选择 InvokeAI 使用模式",
            "Choose InvokeAI User Mode"
        ))
        titleLabel.font = NSFont.systemFont(ofSize: 18, weight: .semibold)
        titleLabel.textColor = .labelColor
        titleLabel.alignment = .center
        titleLabel.translatesAutoresizingMaskIntoConstraints = false

        let subtitleText = allowLANAccess
            ? L10n.t(
                "已开启局域网访问，随时可在「偏好设置 → 引擎配置」调整",
                "LAN access is on. Change anytime in Settings → Engine Config."
            )
            : L10n.t(
                "随时可在「偏好设置 → 引擎配置」中更改此选项",
                "You can change this anytime in Settings → Engine Config."
            )
        let subtitleLabel = NSTextField(labelWithString: subtitleText)
        subtitleLabel.font = NSFont.systemFont(ofSize: 12, weight: .regular)
        subtitleLabel.textColor = .secondaryLabelColor
        subtitleLabel.alignment = .center
        subtitleLabel.translatesAutoresizingMaskIntoConstraints = false

        // Two selectable option cards
        var selectedMultiuser = allowLANAccess

        let singleCard = ModeOptionCard(
            title: L10n.t("单人本地模式", "Single-User Local"),
            badge: allowLANAccess ? nil : L10n.t("推荐", "Recommended"),
            detail: L10n.t(
                "仅在本机个人使用，启动后跳过登录页直达工作台。",
                "For personal use on this Mac. Skips login and opens the workspace directly."
            ),
            isSelected: !selectedMultiuser
        )

        let multiCard = ModeOptionCard(
            title: L10n.t("多用户登录模式", "Multiuser Login"),
            badge: allowLANAccess ? L10n.t("推荐", "Recommended") : nil,
            detail: L10n.t(
                "需要账号登录，适合多人共享或局域网访问。",
                "Requires signing in. Recommended for shared use or LAN access."
            ),
            isSelected: selectedMultiuser
        )

        singleCard.onSelect = {
            selectedMultiuser = false
            singleCard.setSelected(true)
            multiCard.setSelected(false)
        }
        multiCard.onSelect = {
            selectedMultiuser = true
            singleCard.setSelected(false)
            multiCard.setSelected(true)
        }

        let cardsStack = NSStackView(views: [singleCard, multiCard])
        cardsStack.orientation = .vertical
        cardsStack.alignment = .leading
        cardsStack.spacing = 10
        cardsStack.translatesAutoresizingMaskIntoConstraints = false

        let bottomSep = NSBox()
        bottomSep.boxType = .separator
        bottomSep.translatesAutoresizingMaskIntoConstraints = false

        let suppressCheckbox = NSButton(
            checkboxWithTitle: L10n.t("不再提示", "Don't ask again"),
            target: nil,
            action: nil
        )
        suppressCheckbox.font = NSFont.systemFont(ofSize: 12)
        suppressCheckbox.translatesAutoresizingMaskIntoConstraints = false

        let continueBtn = BistrePrimaryButton(title: L10n.t("继续启动", "Continue")) {
            onChoice?(ChoiceResult(
                useMultiuser: selectedMultiuser,
                dontAskAgain: suppressCheckbox.state == .on
            ))
        }
        continueBtn.translatesAutoresizingMaskIntoConstraints = false

        let footer = NSStackView(views: [suppressCheckbox, NSView(), continueBtn])
        footer.orientation = .horizontal
        footer.alignment = .centerY
        footer.translatesAutoresizingMaskIntoConstraints = false

        contentView.addSubview(iconView)
        contentView.addSubview(titleLabel)
        contentView.addSubview(subtitleLabel)
        contentView.addSubview(cardsStack)
        contentView.addSubview(bottomSep)
        contentView.addSubview(footer)

        NSLayoutConstraint.activate([
            bg.topAnchor.constraint(equalTo: contentView.topAnchor),
            bg.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            bg.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            bg.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),

            iconView.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 26),
            iconView.centerXAnchor.constraint(equalTo: contentView.centerXAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 56),
            iconView.heightAnchor.constraint(equalToConstant: 56),

            titleLabel.topAnchor.constraint(equalTo: iconView.bottomAnchor, constant: 12),
            titleLabel.centerXAnchor.constraint(equalTo: contentView.centerXAnchor),

            subtitleLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 4),
            subtitleLabel.centerXAnchor.constraint(equalTo: contentView.centerXAnchor),

            cardsStack.topAnchor.constraint(equalTo: subtitleLabel.bottomAnchor, constant: 20),
            cardsStack.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 28),
            cardsStack.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -28),

            singleCard.widthAnchor.constraint(equalTo: cardsStack.widthAnchor),
            multiCard.widthAnchor.constraint(equalTo: cardsStack.widthAnchor),

            bottomSep.topAnchor.constraint(equalTo: cardsStack.bottomAnchor, constant: 20),
            bottomSep.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 28),
            bottomSep.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -28),

            footer.topAnchor.constraint(equalTo: bottomSep.bottomAnchor, constant: 14),
            footer.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 28),
            footer.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -28),
            footer.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -18),

            continueBtn.widthAnchor.constraint(greaterThanOrEqualToConstant: 108),
            continueBtn.heightAnchor.constraint(equalToConstant: 32)
        ])

        return panel
    }

    private static func presentChooserPanel(allowLANAccess: Bool) -> ChoiceResult? {
        var captured: ChoiceResult?
        let panel = makeChooserPanel(allowLANAccess: allowLANAccess) { choice in
            captured = choice
            NSApp.stopModal(withCode: .OK)
        }
        let closeDelegate = ModalCloseDelegate()
        panel.delegate = closeDelegate
        panel.makeKeyAndOrderFront(nil)
        let response = NSApp.runModal(for: panel)
        panel.delegate = nil
        panel.orderOut(nil)
        return response == .OK ? captured : nil
    }
}

private final class ModalCloseDelegate: NSObject, NSWindowDelegate {
    func windowWillClose(_ notification: Notification) {
        NSApp.stopModal(withCode: .cancel)
    }
}

private final class ModeOptionCard: NSView {
    private let titleLabel = NSTextField(labelWithString: "")
    private let detailLabel = NSTextField(wrappingLabelWithString: "")
    private let radioOuter = NSView()
    private let radioInner = NSView()
    private var isSelected: Bool
    private var isHovered = false
    private var trackingArea: NSTrackingArea?
    var onSelect: (() -> Void)?

    init(title: String, badge: String?, detail: String, isSelected: Bool) {
        self.isSelected = isSelected
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 10
        layer?.borderWidth = 1.25
        translatesAutoresizingMaskIntoConstraints = false

        titleLabel.stringValue = title
        titleLabel.font = NSFont.systemFont(ofSize: 13.5, weight: .semibold)
        titleLabel.textColor = .labelColor

        let titleRow = NSStackView(views: [titleLabel])
        titleRow.orientation = .horizontal
        titleRow.alignment = .centerY
        titleRow.spacing = 7

        if let badge = badge {
            let badgeWrap = NSView()
            badgeWrap.wantsLayer = true
            badgeWrap.layer?.cornerRadius = 6
            badgeWrap.layer?.backgroundColor = MultiuserPromptFlow.bistreInk.withAlphaComponent(0.14).cgColor

            let badgeLbl = NSTextField(labelWithString: badge)
            badgeLbl.font = NSFont.systemFont(ofSize: 10, weight: .semibold)
            badgeLbl.textColor = MultiuserPromptFlow.bistreInk
            badgeLbl.translatesAutoresizingMaskIntoConstraints = false
            badgeWrap.addSubview(badgeLbl)
            NSLayoutConstraint.activate([
                badgeLbl.topAnchor.constraint(equalTo: badgeWrap.topAnchor, constant: 1.5),
                badgeLbl.bottomAnchor.constraint(equalTo: badgeWrap.bottomAnchor, constant: -1.5),
                badgeLbl.leadingAnchor.constraint(equalTo: badgeWrap.leadingAnchor, constant: 6),
                badgeLbl.trailingAnchor.constraint(equalTo: badgeWrap.trailingAnchor, constant: -6)
            ])
            titleRow.addArrangedSubview(badgeWrap)
        }

        detailLabel.stringValue = detail
        detailLabel.font = NSFont.systemFont(ofSize: 11.5, weight: .regular)
        detailLabel.textColor = .secondaryLabelColor
        detailLabel.preferredMaxLayoutWidth = 286

        let textStack = NSStackView(views: [titleRow, detailLabel])
        textStack.orientation = .vertical
        textStack.alignment = .leading
        textStack.spacing = 3
        textStack.translatesAutoresizingMaskIntoConstraints = false

        radioOuter.wantsLayer = true
        radioOuter.layer?.cornerRadius = 9
        radioOuter.layer?.borderWidth = 1.5
        radioOuter.translatesAutoresizingMaskIntoConstraints = false

        radioInner.wantsLayer = true
        radioInner.layer?.cornerRadius = 4.5
        radioInner.translatesAutoresizingMaskIntoConstraints = false
        radioOuter.addSubview(radioInner)

        addSubview(textStack)
        addSubview(radioOuter)

        NSLayoutConstraint.activate([
            radioOuter.widthAnchor.constraint(equalToConstant: 18),
            radioOuter.heightAnchor.constraint(equalToConstant: 18),
            radioOuter.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            radioOuter.centerYAnchor.constraint(equalTo: centerYAnchor),

            radioInner.widthAnchor.constraint(equalToConstant: 9),
            radioInner.heightAnchor.constraint(equalToConstant: 9),
            radioInner.centerXAnchor.constraint(equalTo: radioOuter.centerXAnchor),
            radioInner.centerYAnchor.constraint(equalTo: radioOuter.centerYAnchor),

            textStack.topAnchor.constraint(equalTo: topAnchor, constant: 12),
            textStack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -12),
            textStack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 15),
            textStack.trailingAnchor.constraint(lessThanOrEqualTo: radioOuter.leadingAnchor, constant: -12)
        ])

        let click = NSClickGestureRecognizer(target: self, action: #selector(handleClick))
        addGestureRecognizer(click)
        updateAppearance()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func setSelected(_ selected: Bool) {
        isSelected = selected
        updateAppearance()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingArea { removeTrackingArea(existing) }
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
        updateAppearance()
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        updateAppearance()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateAppearance()
    }

    private func updateAppearance() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            if isSelected {
                layer?.backgroundColor = MultiuserPromptFlow.bistreInk.withAlphaComponent(0.08).cgColor
                layer?.borderColor = MultiuserPromptFlow.bistreInk.withAlphaComponent(0.75).cgColor
                radioOuter.layer?.borderColor = MultiuserPromptFlow.bistreInk.cgColor
                radioInner.layer?.backgroundColor = MultiuserPromptFlow.bistreInk.cgColor
                radioInner.isHidden = false
            } else {
                let fillAlpha: CGFloat = isHovered ? 0.055 : 0.03
                layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(fillAlpha).cgColor
                layer?.borderColor = NSColor.labelColor.withAlphaComponent(isHovered ? 0.16 : 0.10).cgColor
                radioOuter.layer?.borderColor = NSColor.tertiaryLabelColor.cgColor
                radioInner.isHidden = true
            }
        }
    }

    @objc private func handleClick() {
        onSelect?()
    }
}

/// Custom flat Bistre Ink (`#b56d3d`) rounded button that matches `OnboardingPageHTML`.
private final class BistrePrimaryButton: NSView {
    private let label = NSTextField(labelWithString: "")
    private let handler: () -> Void
    private var isHovered = false
    private var trackingArea: NSTrackingArea?

    init(title: String, handler: @escaping () -> Void) {
        self.handler = handler
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 8

        label.stringValue = title
        label.font = NSFont.systemFont(ofSize: 12.5, weight: .medium)
        label.textColor = .white
        label.alignment = .center
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)

        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 18),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -18),
            label.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])

        let click = NSClickGestureRecognizer(target: self, action: #selector(handleClick))
        addGestureRecognizer(click)
        updateFill()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingArea { removeTrackingArea(existing) }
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
        updateFill()
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        updateFill()
    }

    private func updateFill() {
        layer?.backgroundColor = isHovered
            ? NSColor(srgbRed: 0.757, green: 0.467, blue: 0.275, alpha: 1.0).cgColor // #c17746
            : MultiuserPromptFlow.bistreInk.cgColor // #b56d3d
    }

    @objc private func handleClick() {
        handler()
    }
}
