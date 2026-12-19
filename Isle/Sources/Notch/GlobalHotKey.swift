import AppKit
import Carbon.HIToolbox

/// One system-wide hot key (Carbon's, so it needs no Accessibility access). Isle registers
/// a few, numbered from 10 to stay clear of Esc.
@MainActor
final class GlobalHotKey {
    private var hotKey: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private let id: EventHotKeyID
    private let action: () -> Void

    init(number: UInt32, action: @escaping () -> Void) {
        id = EventHotKeyID(signature: HotKeyID.signature, id: number)
        self.action = action
        var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let me = Unmanaged.passUnretained(self).toOpaque()
        InstallEventHandler(GetApplicationEventTarget(), { _, event, userData in
            guard let userData else { return OSStatus(eventNotHandledErr) }
            let hotKey = Unmanaged<GlobalHotKey>.fromOpaque(userData).takeUnretainedValue()
            guard HotKeyID.of(event) == hotKey.id else { return OSStatus(eventNotHandledErr) }
            MainActor.assumeIsolated { hotKey.action() }
            return noErr
        }, 1, &type, me, &handler)
    }

    /// Registers the combination, or none. Returns false when another app holds it.
    @discardableResult
    func set(_ combo: HotKeyCombo?) -> Bool {
        if let hotKey {
            UnregisterEventHotKey(hotKey)
            self.hotKey = nil
        }
        guard let combo else { return true }
        let status = RegisterEventHotKey(combo.keyCode, combo.modifiers, id, GetApplicationEventTarget(), 0, &hotKey)
        return status == noErr
    }
}

/// macOS's own shortcuts that Isle's can collide with, read from the system's settings.
enum SystemShortcuts {
    /// Spotlight's "Show Spotlight search" (⌘Space unless changed) is on. While it is,
    /// Spotlight gets ⌘Space first and Isle's never fires.
    static var spotlightTakesCommandSpace: Bool {
        guard let keys = UserDefaults(suiteName: "com.apple.symbolichotkeys")?.dictionary(forKey: "AppleSymbolicHotKeys"),
              let spotlight = keys["64"] as? [String: Any] else { return true }
        guard (spotlight["enabled"] as? Bool) ?? (spotlight["enabled"] as? Int).map({ $0 != 0 }) ?? true else { return false }
        // Moved to another key, it no longer takes ⌘Space.
        if let value = spotlight["value"] as? [String: Any], let parameters = value["parameters"] as? [Int], parameters.count == 3 {
            return parameters[1] == Int(kVK_Space) && parameters[2] == 1_048_576
        }
        return true
    }

    /// System Settings › Keyboard, where Keyboard Shortcuts… turns Spotlight's off.
    static func openKeyboardSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.Keyboard-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }
}
