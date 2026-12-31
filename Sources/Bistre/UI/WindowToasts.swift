import BistreCore
import Cocoa

/// One corner, one visible toast. Pending items are view factories, so hidden windows do no layout.
final class WindowToasts {
    private weak var host: NSView?
    private var current: NSView?
    private var pendingUpdate: (() -> NSView)?
    private var pendingWarning: (() -> NSView)?
    private var updateTitle: String?
    private var updateSubtitle: String?

    init(host: NSView) { self.host = host }

    func update(title: String, subtitle: String, actionTitle: String,
                onAction: @escaping () -> Void, onDismiss: @escaping () -> Void) {
        if title == updateTitle, subtitle == updateSubtitle { return }
        updateTitle = title
        updateSubtitle = subtitle
        pendingUpdate = { [weak self] in
            let toast = UpdateToastView()
            toast.configure(title: title, subtitle: subtitle, actionTitle: actionTitle)
            toast.onAction = { [weak self] in self?.dismissUpdate(); onAction() }
            toast.onDismiss = { [weak self] in self?.dismissUpdate(); onDismiss() }
            return toast
        }
        if pendingWarning == nil { refresh() }
    }

    func warn(_ warning: PerformanceWarning, config: @escaping () -> Void, logs: @escaping () -> Void) {
        pendingWarning = { [weak self] in
            let toast = PerformanceToastView()
            toast.configure(warning: warning)
            toast.onOpenConfig = { [weak self] in self?.dismissWarning(); config() }
            toast.onOpenLogs = { [weak self] in self?.dismissWarning(); logs() }
            toast.onDismiss = { [weak self] in self?.dismissWarning() }
            return toast
        }
        refresh()
    }

    func dismissUpdate() {
        pendingUpdate = nil
        updateTitle = nil
        updateSubtitle = nil
        if current is UpdateToastView { refresh() }
    }

    func dismissWarning() {
        pendingWarning = nil
        if current is PerformanceToastView { refresh() }
    }

    func refresh() {
        current?.removeFromSuperview()
        current = nil
        guard let host, let window = host.window, window.isVisible, !window.isMiniaturized,
              window.occlusionState.contains(.visible), let create = pendingWarning ?? pendingUpdate else { return }
        let toast = create()
        current = toast
        host.addSubview(toast)
        NSLayoutConstraint.activate([
            toast.trailingAnchor.constraint(equalTo: host.trailingAnchor, constant: -18),
            toast.bottomAnchor.constraint(equalTo: host.bottomAnchor, constant: -18)
        ])
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        toast.alphaValue = 0
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.16
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            toast.animator().alphaValue = 1
        }
    }
}
