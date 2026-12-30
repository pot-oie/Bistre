import BistreCore
import Cocoa

/// Centered, Sparkle / Native macOS Whitespace-style update panel (following `docs/DESIGN.md`).
/// Unifies single-component (Bistre or InvokeAI) and dual-component updates in one
/// non-blocking `NonactivatingPanel` with Bistre Ink (`#b56d3d`) primary actions.
final class UpdateWindowController: NSWindowController, NSWindowDelegate {
    struct UpdateRowItem {
        let target: UpdateTarget
        let name: String
        let versionTransition: String
        let detail: String
        let primaryTitle: String
        let showReleaseNotes: Bool
        let onPrimary: () -> Void
        let onReleaseNotes: (() -> Void)?
        let onSkip: () -> Void
    }

    private let iconView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let subtitleLabel = NSTextField(wrappingLabelWithString: "")
    private let rowsStack = NSStackView()
    private let laterButton = NSButton(title: "", target: nil, action: nil)

    private var currentItems: [UpdateRowItem] = []
    private let panelWidth: CGFloat = 388

    init() {
        let panel = NonactivatingPanel(
            contentRect: NSRect(x: 0, y: 0, width: 388, height: 300),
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
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setupUI() {
        guard let contentView = window?.contentView else { return }

        let bg = NSVisualEffectView()
        bg.material = .popover
        bg.blendingMode = .behindWindow
        bg.state = .followsWindowActiveState
        bg.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(bg)

        iconView.image = NSApp.applicationIconImage
        iconView.imageScaling = .scaleProportionallyUpOrDown
        iconView.translatesAutoresizingMaskIntoConstraints = false

        titleLabel.font = NSFont.systemFont(ofSize: 18, weight: .semibold)
        titleLabel.textColor = .labelColor
        titleLabel.alignment = .center
        titleLabel.translatesAutoresizingMaskIntoConstraints = false

        subtitleLabel.font = NSFont.systemFont(ofSize: 12, weight: .regular)
        subtitleLabel.textColor = .secondaryLabelColor
        subtitleLabel.alignment = .center
        subtitleLabel.preferredMaxLayoutWidth = panelWidth - 56
        subtitleLabel.translatesAutoresizingMaskIntoConstraints = false

        let topSep = makeSeparator()

        rowsStack.orientation = .vertical
        rowsStack.alignment = .leading
        rowsStack.spacing = 12
        rowsStack.translatesAutoresizingMaskIntoConstraints = false

        let bottomSep = makeSeparator()

        laterButton.isBordered = false
        laterButton.font = NSFont.systemFont(ofSize: 12, weight: .regular)
        laterButton.contentTintColor = .secondaryLabelColor
        laterButton.target = self
        laterButton.action = #selector(handleClose)
        laterButton.keyEquivalent = "\u{1b}"
        laterButton.translatesAutoresizingMaskIntoConstraints = false

        contentView.addSubview(iconView)
        contentView.addSubview(titleLabel)
        contentView.addSubview(subtitleLabel)
        contentView.addSubview(topSep)
        contentView.addSubview(rowsStack)
        contentView.addSubview(bottomSep)
        contentView.addSubview(laterButton)

        NSLayoutConstraint.activate([
            bg.topAnchor.constraint(equalTo: contentView.topAnchor),
            bg.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            bg.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            bg.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),

            iconView.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 26),
            iconView.centerXAnchor.constraint(equalTo: contentView.centerXAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 60),
            iconView.heightAnchor.constraint(equalToConstant: 60),

            titleLabel.topAnchor.constraint(equalTo: iconView.bottomAnchor, constant: 12),
            titleLabel.centerXAnchor.constraint(equalTo: contentView.centerXAnchor),
            titleLabel.leadingAnchor.constraint(greaterThanOrEqualTo: contentView.leadingAnchor, constant: 24),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: contentView.trailingAnchor, constant: -24),

            subtitleLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 5),
            subtitleLabel.centerXAnchor.constraint(equalTo: contentView.centerXAnchor),
            subtitleLabel.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 28),
            subtitleLabel.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -28),

            topSep.topAnchor.constraint(equalTo: subtitleLabel.bottomAnchor, constant: 16),
            topSep.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 24),
            topSep.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -24),

            rowsStack.topAnchor.constraint(equalTo: topSep.bottomAnchor, constant: 14),
            rowsStack.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 24),
            rowsStack.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -24),

            bottomSep.topAnchor.constraint(equalTo: rowsStack.bottomAnchor, constant: 16),
            bottomSep.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 24),
            bottomSep.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -24),

            laterButton.topAnchor.constraint(equalTo: bottomSep.bottomAnchor, constant: 10),
            laterButton.centerXAnchor.constraint(equalTo: contentView.centerXAnchor),
            laterButton.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -16)
        ])
    }

    private func makeSeparator() -> NSBox {
        let sep = NSBox()
        sep.boxType = .separator
        sep.translatesAutoresizingMaskIntoConstraints = false
        return sep
    }

    func present(title: String, subtitle: String, items: [UpdateRowItem]) {
        currentItems = items
        titleLabel.stringValue = title
        subtitleLabel.stringValue = subtitle
        laterButton.title = L10n.t("稍后再说", "Later")

        for view in rowsStack.arrangedSubviews {
            rowsStack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }

        for (idx, item) in items.enumerated() {
            if idx > 0 {
                let divider = makeSeparator()
                rowsStack.addArrangedSubview(divider)
                divider.widthAnchor.constraint(equalTo: rowsStack.widthAnchor).isActive = true
            }
            let row = UpdateItemRowView(item: item) { [weak self] in
                self?.window?.orderOut(nil)
            }
            rowsStack.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: rowsStack.widthAnchor).isActive = true
        }

        window?.contentView?.layoutSubtreeIfNeeded()
        if let fitting = window?.contentView?.fittingSize {
            let targetHeight = max(250, fitting.height)
            window?.setContentSize(NSSize(width: panelWidth, height: targetHeight))
        }
        window?.center()
        window?.orderFrontRegardless()
    }

    func setCustomIcon(_ image: NSImage) {
        iconView.image = image
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        sender.orderOut(nil)
        return false
    }

    @objc private func handleClose() {
        window?.orderOut(nil)
    }
}

// MARK: - Update Row View
private final class UpdateItemRowView: NSView {
    private let item: UpdateWindowController.UpdateRowItem
    private let onDismissPanel: () -> Void

    init(item: UpdateWindowController.UpdateRowItem, onDismissPanel: @escaping () -> Void) {
        self.item = item
        self.onDismissPanel = onDismissPanel
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        setup()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setup() {
        let nameLabel = NSTextField(labelWithString: item.name)
        nameLabel.font = NSFont.systemFont(ofSize: 13.5, weight: .semibold)
        nameLabel.textColor = .labelColor

        let versionPill = UpdateVersionPill(text: item.versionTransition)

        let titleRow = NSStackView(views: [nameLabel, versionPill])
        titleRow.orientation = .horizontal
        titleRow.alignment = .centerY
        titleRow.spacing = 8

        let detailLabel = NSTextField(wrappingLabelWithString: item.detail)
        detailLabel.font = NSFont.systemFont(ofSize: 11.5, weight: .regular)
        detailLabel.textColor = .secondaryLabelColor
        detailLabel.preferredMaxLayoutWidth = 236

        var linkViews: [NSView] = []
        if item.showReleaseNotes {
            let notesBtn = makeLinkButton(title: L10n.t("更新日志", "Release Notes"), action: #selector(handleNotes))
            linkViews.append(notesBtn)
            let dot = NSTextField(labelWithString: "·")
            dot.font = NSFont.systemFont(ofSize: 11)
            dot.textColor = .tertiaryLabelColor
            linkViews.append(dot)
        }
        let skipBtn = makeLinkButton(title: L10n.t("忽略此版本", "Skip This Version"), action: #selector(handleSkip))
        linkViews.append(skipBtn)

        let linksRow = NSStackView(views: linkViews)
        linksRow.orientation = .horizontal
        linksRow.alignment = .centerY
        linksRow.spacing = 5

        let leftStack = NSStackView(views: [titleRow, detailLabel, linksRow])
        leftStack.orientation = .vertical
        leftStack.alignment = .leading
        leftStack.spacing = 4
        leftStack.translatesAutoresizingMaskIntoConstraints = false

        let primaryBtn = BistrePrimaryButton(title: item.primaryTitle)
        primaryBtn.target = self
        primaryBtn.action = #selector(handlePrimary)
        primaryBtn.translatesAutoresizingMaskIntoConstraints = false

        addSubview(leftStack)
        addSubview(primaryBtn)

        NSLayoutConstraint.activate([
            leftStack.topAnchor.constraint(equalTo: topAnchor, constant: 2),
            leftStack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -2),
            leftStack.leadingAnchor.constraint(equalTo: leadingAnchor),
            leftStack.trailingAnchor.constraint(lessThanOrEqualTo: primaryBtn.leadingAnchor, constant: -12),

            primaryBtn.centerYAnchor.constraint(equalTo: centerYAnchor),
            primaryBtn.trailingAnchor.constraint(equalTo: trailingAnchor),
            primaryBtn.heightAnchor.constraint(equalToConstant: 28)
        ])
    }

    private func makeLinkButton(title: String, action: Selector) -> NSButton {
        let btn = NSButton(title: title, target: self, action: action)
        btn.isBordered = false
        btn.font = NSFont.systemFont(ofSize: 11, weight: .regular)
        btn.contentTintColor = .tertiaryLabelColor
        return btn
    }

    @objc private func handlePrimary() {
        onDismissPanel()
        item.onPrimary()
    }

    @objc private func handleNotes() {
        item.onReleaseNotes?()
    }

    @objc private func handleSkip() {
        onDismissPanel()
        item.onSkip()
    }
}

private final class UpdateVersionPill: NSView {
    init(text: String) {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 9
        translatesAutoresizingMaskIntoConstraints = false

        let label = NSTextField(labelWithString: text)
        label.font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        label.textColor = .secondaryLabelColor
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)

        NSLayoutConstraint.activate([
            label.topAnchor.constraint(equalTo: topAnchor, constant: 2),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -2),
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 7),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -7)
        ])
        updateFill()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateFill()
    }

    private func updateFill() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(0.08).cgColor
        }
    }
}

private final class BistrePrimaryButton: NSButton {
    private static let baseColor = NSColor(srgbRed: 0.710, green: 0.427, blue: 0.239, alpha: 1.0)
    private static let hoverColor = NSColor(srgbRed: 0.757, green: 0.467, blue: 0.275, alpha: 1.0)
    private static let textColor = NSColor(srgbRed: 0.980, green: 0.973, blue: 0.957, alpha: 1.0)

    private var tracking: NSTrackingArea?
    private var isHovered = false {
        didSet { updateBg() }
    }

    init(title: String) {
        super.init(frame: .zero)
        isBordered = false
        wantsLayer = true
        layer?.cornerRadius = 7
        layer?.masksToBounds = true
        setContentHuggingPriority(.required, for: .horizontal)
        setContentCompressionResistancePriority(.required, for: .horizontal)
        let font = NSFont.systemFont(ofSize: 12, weight: .semibold)
        attributedTitle = NSAttributedString(
            string: title,
            attributes: [.font: font, .foregroundColor: Self.textColor]
        )
        updateBg()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var intrinsicContentSize: NSSize {
        let base = super.intrinsicContentSize
        return NSSize(width: max(74, base.width + 24), height: 28)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let t = tracking { removeTrackingArea(t) }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        tracking = area
    }

    override func mouseEntered(with event: NSEvent) { isHovered = true }
    override func mouseExited(with event: NSEvent) { isHovered = false }

    private func updateBg() {
        layer?.backgroundColor = (isHovered ? Self.hoverColor : Self.baseColor).cgColor
    }
}
