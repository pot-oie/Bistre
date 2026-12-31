import BistreCore
import Cocoa
import SwiftUI

/// Thin `NonactivatingPanel` host for the modern SwiftUI grouped-card Settings UI.
final class PreferencesWindowController: NSWindowController, NSWindowDelegate {
    var hasPendingWrite: Bool { viewModel.isSaving || viewModel.isPatchingLocale }
    var canModifyInstallation: () -> Bool = { true } {
        didSet { viewModel.canModifyInstallation = canModifyInstallation }
    }
    private let viewModel = PreferencesViewModel()
    private let panelWidth: CGFloat = 560
    private let panelHeight: CGFloat = 610
    private var lastFeedbackToken: UUID?

    var onSettingsChanged: ((Bool) -> Void)?
    var onShowAbout: (() -> Void)?
    var onHardReloadWebUI: (() -> Void)?
    var isBackendActiveProvider: (() -> Bool)?

    init() {
        let panel = NonactivatingPanel(
            contentRect: NSRect(x: 0, y: 0, width: 560, height: 610),
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        panel.title = L10n.t("Bistre 偏好设置", "Bistre Settings")
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.isMovableByWindowBackground = false
        panel.becomesKeyOnlyIfNeeded = false
        panel.standardWindowButton(.miniaturizeButton)?.isHidden = true
        panel.standardWindowButton(.zoomButton)?.isHidden = true
        panel.center()
        super.init(window: panel)
        panel.delegate = self

        viewModel.hostWindow = panel
        viewModel.onSaveComplete = { [weak self] needsRestart in
            guard let self else { return }
            let backendActive = self.isBackendActiveProvider?() ?? false
            self.viewModel.saveFeedbackText = needsRestart
                ? L10n.t("已保存，重启 InvokeAI 后生效", "Saved · Applies on restart")
                : L10n.t("设置已保存", "Settings Saved")

            let feedbackToken = UUID()
            self.lastFeedbackToken = feedbackToken
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [weak self] in
                guard let self, self.lastFeedbackToken == feedbackToken else { return }
                self.viewModel.saveFeedbackText = nil
            }

            DispatchQueue.main.async {
                self.onSettingsChanged?(needsRestart && backendActive)
            }
        }
        viewModel.onCancel = { [weak self] in
            self?.dismissPanel()
        }
        viewModel.onShowAbout = { [weak self] in
            self?.onShowAbout?()
        }
        viewModel.onHardReloadWebUI = { [weak self] in
            self?.onHardReloadWebUI?()
        }

        setupContent(in: panel)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setupContent(in panel: NSWindow) {
        guard let contentView = panel.contentView else { return }

        let bg = NSVisualEffectView()
        bg.material = .popover
        bg.blendingMode = .behindWindow
        bg.state = .followsWindowActiveState
        bg.translatesAutoresizingMaskIntoConstraints = false

        let hosting = FirstMouseHostingView(rootView: PreferencesRootView(model: viewModel))
        hosting.translatesAutoresizingMaskIntoConstraints = false

        contentView.addSubview(bg)
        contentView.addSubview(hosting)

        NSLayoutConstraint.activate([
            bg.topAnchor.constraint(equalTo: contentView.topAnchor),
            bg.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            bg.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            bg.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),

            hosting.topAnchor.constraint(equalTo: contentView.topAnchor),
            hosting.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            hosting.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            hosting.trailingAnchor.constraint(equalTo: contentView.trailingAnchor)
        ])
    }

    func updateRunningPort(_ port: Int?) {
        if viewModel.runningPort != port { viewModel.runningPort = port }
    }

    func selectTabForPreview(_ tab: PreferencesTab) {
        viewModel.selectedTab = tab
    }

    func refreshLocalization() {
        window?.title = L10n.t("Bistre 偏好设置", "Bistre Settings")
        viewModel.refreshLocalization()
    }

    func loadValues() {
        viewModel.loadFromStore()
    }

    func showAndFocus(tab: PreferencesTab? = nil) {
        if window?.isVisible != true { viewModel.loadFromStore() }
        if let tab = tab {
            viewModel.selectedTab = tab
        }
        // Make the non-activating panel key without calling NSApp.activate(),
        // so SwiftUI controls respond reliably on first click while the background main window stays untouched.
        window?.orderFrontRegardless()
        window?.makeKey()
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        dismissPanel()
        return false
    }

    private func dismissPanel() {
        guard !hasPendingWrite else { NSSound.beep(); return }
        if viewModel.hasEdits {
            let alert = NSAlert()
            alert.messageText = L10n.t("放弃未保存的修改？", "Discard unsaved changes?")
            alert.addButton(withTitle: L10n.t("继续编辑", "Keep Editing"))
            alert.addButton(withTitle: L10n.t("放弃修改", "Discard Changes"))
            guard alert.runModal() == .alertSecondButtonReturn else { return }
        }
        window?.orderOut(nil)
    }
}

/// Ensures SwiftUI buttons, toggles, and pickers inside a `.nonactivatingPanel`
/// always receive the very first mouse-down event without requiring a prior focus click.
private final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }
}
