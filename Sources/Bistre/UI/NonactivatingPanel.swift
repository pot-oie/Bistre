import Cocoa

/// Pure non-activating floating utility panel for macOS menu bar tools.
/// Presents reliably above any frontmost app via `orderFrontRegardless()` without
/// activating the host application or pulling background main windows forward.
final class NonactivatingPanel: NSPanel {
    override init(
        contentRect: NSRect,
        styleMask style: NSWindow.StyleMask,
        backing backingStoreType: NSWindow.BackingStoreType,
        defer flag: Bool
    ) {
        var mask = style
        mask.insert(.nonactivatingPanel)
        super.init(contentRect: contentRect, styleMask: mask, backing: backingStoreType, defer: flag)

        isFloatingPanel = true
        level = .floating
        hidesOnDeactivate = false
        becomesKeyOnlyIfNeeded = true
        isReleasedWhenClosed = false
        collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    /// Standard macOS HIG: pressing Esc dismisses auxiliary floating panels.
    override func cancelOperation(_ sender: Any?) {
        performClose(sender)
    }
}
