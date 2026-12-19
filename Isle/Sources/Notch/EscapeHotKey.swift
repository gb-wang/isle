import Carbon.HIToolbox

/// Esc as a system hot key, held only while the notch is open, so Esc closes it from any
/// app without Accessibility access. While it's held, Esc goes to the
/// notch rather than the app in front.
@MainActor
final class EscapeHotKey {
    private var hotKey: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private let action: () -> Void

    nonisolated static let id = EventHotKeyID(signature: HotKeyID.signature, id: 1)

    init(action: @escaping () -> Void) {
        self.action = action
        var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let me = Unmanaged.passUnretained(self).toOpaque()
        InstallEventHandler(GetApplicationEventTarget(), { _, event, userData in
            guard let userData, HotKeyID.of(event) == EscapeHotKey.id else { return OSStatus(eventNotHandledErr) }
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
                RegisterEventHotKey(UInt32(kVK_Escape), 0, Self.id, GetApplicationEventTarget(), 0, &hotKey)
            } else if let hotKey {
                UnregisterEventHotKey(hotKey)
                self.hotKey = nil
            }
        }
    }
}

/// Isle's hot keys share one signature ("ISLE") and tell each other apart by number;
/// each handler passes on the ones that aren't its own.
nonisolated enum HotKeyID {
    static let signature = OSType(0x4953_4C45)

    static func of(_ event: EventRef?) -> EventHotKeyID? {
        guard let event else { return nil }
        var id = EventHotKeyID()
        let status = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                       nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
        return status == noErr ? id : nil
    }
}

extension EventHotKeyID: @retroactive Equatable {
    public static func == (a: EventHotKeyID, b: EventHotKeyID) -> Bool { a.signature == b.signature && a.id == b.id }
}
