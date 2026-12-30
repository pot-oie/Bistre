import Cocoa
import Carbon

/// Encapsulates macOS system-level events (sleep/wake recovery and global Carbon hotkey).
final class SystemEventMonitor {
    var onSystemWake: (() -> Void)?
    var onGlobalHotkey: (() -> Void)?

    private var wakeObserver: NSObjectProtocol?
    private var hotKeyRef: EventHotKeyRef?
    private var eventHandlerRef: EventHandlerRef?

    // Static trampoline for C callback
    private static weak var activeInstance: SystemEventMonitor?

    init() {
        Self.activeInstance = self
        setupWakeObserver()
    }

    deinit {
        if let obs = wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(obs)
        }
        unregisterGlobalHotkey()
    }

    private func setupWakeObserver() {
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.onSystemWake?()
        }
    }

    /// Registers global hotkey Control + Option + I (zero accessibility permissions required).
    func setGlobalHotkeyEnabled(_ enabled: Bool) {
        if enabled {
            registerGlobalHotkey()
        } else {
            unregisterGlobalHotkey()
        }
    }

    private func registerGlobalHotkey() {
        guard hotKeyRef == nil else { return }

        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )

        let callback: EventHandlerUPP = { _, _, _ in
            DispatchQueue.main.async {
                SystemEventMonitor.activeInstance?.onGlobalHotkey?()
            }
            return noErr
        }

        InstallEventHandler(
            GetApplicationEventTarget(),
            callback,
            1,
            &eventType,
            nil,
            &eventHandlerRef
        )

        let hotKeyID = EventHotKeyID(signature: OSType(0x494E564B), id: 1) // 'INVK'
        let modifiers = UInt32(controlKey | optionKey)
        let keyCode = UInt32(kVK_ANSI_I)

        RegisterEventHotKey(
            keyCode,
            modifiers,
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &hotKeyRef
        )
    }

    private func unregisterGlobalHotkey() {
        if let hk = hotKeyRef {
            UnregisterEventHotKey(hk)
            hotKeyRef = nil
        }
        if let handler = eventHandlerRef {
            RemoveEventHandler(handler)
            eventHandlerRef = nil
        }
    }
}
