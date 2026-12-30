import Cocoa

/// Non-intrusive, Sparkle-inspired in-app floating toast banner for update notifications.
/// Uses native `NSVisualEffectView` (`.hudWindow`), single Bistre ink accent (`#b56d3d`),
/// and never steals keyboard focus or blocks canvas interaction outside its bounds.
final class UpdateToastView: NSView {
    private let effectView = NSVisualEffectView()
    private let accentDot = NSView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let subtitleLabel = NSTextField(labelWithString: "")
    private let actionButton = ToastActionButton()
    private let closeButton = NSButton()

    var onAction: (() -> Void)?
    var onDismiss: (() -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setup()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setup() {
        wantsLayer = true
        translatesAutoresizingMaskIntoConstraints = false

        // Soft native elevation shadow
        let shadow = NSShadow()
        shadow.shadowBlurRadius = 18
        shadow.shadowOffset = NSSize(width: 0, height: -5)
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.24)
        self.shadow = shadow

        effectView.material = .hudWindow
        effectView.blendingMode = .withinWindow
        effectView.state = .active
        effectView.wantsLayer = true
        effectView.layer?.cornerRadius = 12
        effectView.layer?.masksToBounds = true
        effectView.layer?.borderWidth = 1
        effectView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(effectView)

        accentDot.wantsLayer = true
        accentDot.layer?.cornerRadius = 4
        accentDot.layer?.backgroundColor = NSColor(srgbRed: 0.710, green: 0.427, blue: 0.239, alpha: 1.0).cgColor
        accentDot.translatesAutoresizingMaskIntoConstraints = false

        titleLabel.font = NSFont.systemFont(ofSize: 12.5, weight: .semibold)
        titleLabel.textColor = .labelColor
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.translatesAutoresizingMaskIntoConstraints = false

        subtitleLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .regular)
        subtitleLabel.textColor = .secondaryLabelColor
        subtitleLabel.lineBreakMode = .byTruncatingTail
        subtitleLabel.translatesAutoresizingMaskIntoConstraints = false

        let textStack = NSStackView(views: [titleLabel, subtitleLabel])
        textStack.orientation = .vertical
        textStack.alignment = .leading
        textStack.spacing = 2
        textStack.translatesAutoresizingMaskIntoConstraints = false

        actionButton.target = self
        actionButton.action = #selector(handleAction)
        actionButton.translatesAutoresizingMaskIntoConstraints = false

        closeButton.isBordered = false
        closeButton.bezelStyle = .inline
        closeButton.title = ""
        if let sym = NSImage(systemSymbolName: "xmark", accessibilityDescription: "Dismiss") {
            let cfg = NSImage.SymbolConfiguration(pointSize: 10.5, weight: .medium)
            closeButton.image = sym.withSymbolConfiguration(cfg)
        } else {
            closeButton.title = "×"
        }
        closeButton.contentTintColor = .tertiaryLabelColor
        closeButton.target = self
        closeButton.action = #selector(handleDismiss)
        closeButton.translatesAutoresizingMaskIntoConstraints = false

        effectView.addSubview(accentDot)
        effectView.addSubview(textStack)
        effectView.addSubview(actionButton)
        effectView.addSubview(closeButton)

        NSLayoutConstraint.activate([
            widthAnchor.constraint(greaterThanOrEqualToConstant: 316),
            widthAnchor.constraint(lessThanOrEqualToConstant: 368),

            effectView.topAnchor.constraint(equalTo: topAnchor),
            effectView.bottomAnchor.constraint(equalTo: bottomAnchor),
            effectView.leadingAnchor.constraint(equalTo: leadingAnchor),
            effectView.trailingAnchor.constraint(equalTo: trailingAnchor),

            accentDot.widthAnchor.constraint(equalToConstant: 8),
            accentDot.heightAnchor.constraint(equalToConstant: 8),
            accentDot.leadingAnchor.constraint(equalTo: effectView.leadingAnchor, constant: 14),
            accentDot.centerYAnchor.constraint(equalTo: titleLabel.centerYAnchor),

            textStack.leadingAnchor.constraint(equalTo: accentDot.trailingAnchor, constant: 10),
            textStack.topAnchor.constraint(equalTo: effectView.topAnchor, constant: 12),
            textStack.bottomAnchor.constraint(equalTo: effectView.bottomAnchor, constant: -12),
            textStack.trailingAnchor.constraint(lessThanOrEqualTo: actionButton.leadingAnchor, constant: -12),

            actionButton.centerYAnchor.constraint(equalTo: effectView.centerYAnchor),
            actionButton.trailingAnchor.constraint(equalTo: closeButton.leadingAnchor, constant: -6),
            actionButton.heightAnchor.constraint(equalToConstant: 26),

            closeButton.centerYAnchor.constraint(equalTo: effectView.centerYAnchor),
            closeButton.trailingAnchor.constraint(equalTo: effectView.trailingAnchor, constant: -10),
            closeButton.widthAnchor.constraint(equalToConstant: 22),
            closeButton.heightAnchor.constraint(equalToConstant: 22)
        ])

        updateBorderColor()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateBorderColor()
    }

    private func updateBorderColor() {
        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let borderColor = isDark
            ? NSColor.white.withAlphaComponent(0.11)
            : NSColor.black.withAlphaComponent(0.10)
        effectView.layer?.borderColor = borderColor.cgColor
    }

    func configure(title: String, subtitle: String, actionTitle: String) {
        titleLabel.stringValue = title
        subtitleLabel.stringValue = subtitle
        actionButton.configure(title: actionTitle)
    }

    @objc private func handleAction() {
        onAction?()
    }

    @objc private func handleDismiss() {
        onDismiss?()
    }
}

/// Bistre Ink primary pill button (`#b56d3d`, hover `#c17746`, `#faf8f4` text).
private final class ToastActionButton: NSButton {
    private static let baseColor = NSColor(srgbRed: 0.710, green: 0.427, blue: 0.239, alpha: 1.0)
    private static let hoverColor = NSColor(srgbRed: 0.757, green: 0.467, blue: 0.275, alpha: 1.0)
    private static let textColor = NSColor(srgbRed: 0.980, green: 0.973, blue: 0.957, alpha: 1.0)

    private var tracking: NSTrackingArea?
    private var isHovered = false {
        didSet { updateBackground() }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        isBordered = false
        wantsLayer = true
        layer?.cornerRadius = 7
        layer?.masksToBounds = true
        setContentHuggingPriority(.required, for: .horizontal)
        setContentCompressionResistancePriority(.required, for: .horizontal)
        updateBackground()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(title: String) {
        let font = NSFont.systemFont(ofSize: 12, weight: .semibold)
        attributedTitle = NSAttributedString(
            string: title,
            attributes: [.font: font, .foregroundColor: Self.textColor]
        )
        invalidateIntrinsicContentSize()
    }

    override var intrinsicContentSize: NSSize {
        let base = super.intrinsicContentSize
        return NSSize(width: max(54, base.width + 22), height: 26)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let t = tracking { removeTrackingArea(t) }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        tracking = area
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
    }

    private func updateBackground() {
        layer?.backgroundColor = (isHovered ? Self.hoverColor : Self.baseColor).cgColor
    }
}
