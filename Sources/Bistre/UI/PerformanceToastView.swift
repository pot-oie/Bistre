import BistreCore
import Cocoa

/// Non-intrusive frosted warning toast shown at the bottom-right of the main window
/// when InvokeAI hits Apple Silicon memory/VRAM/Swap bottlenecks.
/// Follows `docs/DESIGN.md`: `.hudWindow` vibrancy, clean actions, zero focus stealing.
final class PerformanceToastView: NSView {
    private let effectView = NSVisualEffectView()
    private let accentDot = NSView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let subtitleLabel = NSTextField(wrappingLabelWithString: "")
    private let configButton = NSButton(title: "", target: nil, action: nil)
    private let logsButton = NSButton(title: "", target: nil, action: nil)
    private let closeButton = NSButton()

    var onOpenConfig: (() -> Void)?
    var onOpenLogs: (() -> Void)?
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

        let shadow = NSShadow()
        shadow.shadowBlurRadius = 18
        shadow.shadowOffset = NSSize(width: 0, height: -5)
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.26)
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
        accentDot.layer?.backgroundColor = NSColor.systemOrange.cgColor
        accentDot.translatesAutoresizingMaskIntoConstraints = false

        titleLabel.font = NSFont.systemFont(ofSize: 12.5, weight: .semibold)
        titleLabel.textColor = .labelColor
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.translatesAutoresizingMaskIntoConstraints = false

        subtitleLabel.font = NSFont.systemFont(ofSize: 11.5, weight: .regular)
        subtitleLabel.textColor = .secondaryLabelColor
        subtitleLabel.preferredMaxLayoutWidth = 304
        subtitleLabel.translatesAutoresizingMaskIntoConstraints = false

        configButton.bezelStyle = .rounded
        configButton.controlSize = .small
        configButton.font = NSFont.systemFont(ofSize: 11.5, weight: .medium)
        configButton.target = self
        configButton.action = #selector(handleConfig)

        logsButton.bezelStyle = .rounded
        logsButton.controlSize = .small
        logsButton.font = NSFont.systemFont(ofSize: 11.5, weight: .regular)
        logsButton.target = self
        logsButton.action = #selector(handleLogs)

        let buttonsRow = NSStackView(views: [configButton, logsButton])
        buttonsRow.orientation = .horizontal
        buttonsRow.spacing = 8
        buttonsRow.translatesAutoresizingMaskIntoConstraints = false

        let bodyStack = NSStackView(views: [titleLabel, subtitleLabel, buttonsRow])
        bodyStack.orientation = .vertical
        bodyStack.alignment = .leading
        bodyStack.spacing = 5
        bodyStack.setCustomSpacing(8, after: subtitleLabel)
        bodyStack.translatesAutoresizingMaskIntoConstraints = false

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
        effectView.addSubview(bodyStack)
        effectView.addSubview(closeButton)

        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: 368),

            effectView.topAnchor.constraint(equalTo: topAnchor),
            effectView.bottomAnchor.constraint(equalTo: bottomAnchor),
            effectView.leadingAnchor.constraint(equalTo: leadingAnchor),
            effectView.trailingAnchor.constraint(equalTo: trailingAnchor),

            accentDot.widthAnchor.constraint(equalToConstant: 8),
            accentDot.heightAnchor.constraint(equalToConstant: 8),
            accentDot.leadingAnchor.constraint(equalTo: effectView.leadingAnchor, constant: 14),
            accentDot.centerYAnchor.constraint(equalTo: titleLabel.centerYAnchor),

            closeButton.topAnchor.constraint(equalTo: effectView.topAnchor, constant: 10),
            closeButton.trailingAnchor.constraint(equalTo: effectView.trailingAnchor, constant: -10),
            closeButton.widthAnchor.constraint(equalToConstant: 22),
            closeButton.heightAnchor.constraint(equalToConstant: 22),

            bodyStack.topAnchor.constraint(equalTo: effectView.topAnchor, constant: 12),
            bodyStack.bottomAnchor.constraint(equalTo: effectView.bottomAnchor, constant: -12),
            bodyStack.leadingAnchor.constraint(equalTo: accentDot.trailingAnchor, constant: 10),
            bodyStack.trailingAnchor.constraint(equalTo: closeButton.leadingAnchor, constant: -6)
        ])

        updateBorderColor()
    }

    func configure(warning: PerformanceWarning) {
        titleLabel.stringValue = warning.title
        subtitleLabel.stringValue = warning.subtitle
        configButton.title = L10n.t("引擎配置…", "Engine Config…")
        logsButton.title = L10n.t("查看日志", "Live Logs")

        switch warning {
        case .highSwap:
            accentDot.layer?.backgroundColor = NSColor.systemRed.cgColor
        case .vramShortfall, .sdpaMaterialization:
            accentDot.layer?.backgroundColor = NSColor.systemOrange.cgColor
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateBorderColor()
    }

    private func updateBorderColor() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            effectView.layer?.borderColor = NSColor.labelColor.withAlphaComponent(0.12).cgColor
        }
    }

    @objc private func handleConfig() { onOpenConfig?() }
    @objc private func handleLogs() { onOpenLogs?() }
    @objc private func handleDismiss() { onDismiss?() }
}
