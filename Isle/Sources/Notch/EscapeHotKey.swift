import Carbon.HIToolbox

/// Esc as a system hot key, held only while the notch is open, so Esc closes it from any
/// app without Accessibility access. While it's held, Esc goes to the
/// notch rather than the app in front.
@MainActor
final class EscapeHotKey {
    private var hotKey: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private let action: () -> Void

    init(action: @escaping () -> Void) {
        self.action = action
        var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let me = Unmanaged.passUnretained(self).toOpaque()
        InstallEventHandler(GetApplicationEventTarget(), { _, _, userData in
            guard let userData else { return OSStatus(eventNotHandledErr) }
            let hotKey = Unmanaged<EscapeHotKey>.fromOpaque(userData).takeUnretainedValue()
            MainActor.assumeIsolated { hotKey.action() }
            return noErr
        }, 1, &type, me, &handler)
    }

    var isEnabled: Bool {
        get { hotKey != nil }
        set {
            guard newValue != isEnabled else { return }
            if newValue {
                let id = EventHotKeyID(signature: OSType(0x4953_4C45), id: 1) // "ISLE"
                RegisterEventHotKey(UInt32(kVK_Escape), 0, id, GetApplicationEventTarget(), 0, &hotKey)
            } else if let hotKey {
                UnregisterEventHotKey(hotKey)
                self.hotKey = nil
            }
        }
    }
}
