import AppKit
import Carbon.HIToolbox

/// A key combination for a global hot key, stored as its key code and Carbon modifiers.
struct HotKeyCombo: Codable, Hashable, Sendable {
    var keyCode: UInt32
    var modifiers: UInt32

    static let commandSpace = HotKeyCombo(keyCode: UInt32(kVK_Space), modifiers: UInt32(cmdKey))
    static let optionSpace = HotKeyCombo(keyCode: UInt32(kVK_Space), modifiers: UInt32(optionKey))
    static let controlSpace = HotKeyCombo(keyCode: UInt32(kVK_Space), modifiers: UInt32(controlKey))
    static let commandShiftSpace = HotKeyCombo(keyCode: UInt32(kVK_Space), modifiers: UInt32(cmdKey | shiftKey))
    static let commandShiftV = HotKeyCombo(keyCode: UInt32(kVK_ANSI_V), modifiers: UInt32(cmdKey | shiftKey))
    static let optionCommandV = HotKeyCombo(keyCode: UInt32(kVK_ANSI_V), modifiers: UInt32(cmdKey | optionKey))
    static let controlCommandSpace = HotKeyCombo(keyCode: UInt32(kVK_Space), modifiers: UInt32(cmdKey | controlKey))
    static let optionCommandE = HotKeyCombo(keyCode: UInt32(kVK_ANSI_E), modifiers: UInt32(cmdKey | optionKey))

    var title: String {
        var text = ""
        if modifiers & UInt32(controlKey) != 0 { text += "⌃" }
        if modifiers & UInt32(optionKey) != 0 { text += "⌥" }
        if modifiers & UInt32(shiftKey) != 0 { text += "⇧" }
        if modifiers & UInt32(cmdKey) != 0 { text += "⌘" }
        switch Int(keyCode) {
        case kVK_Space: text += "Space"
        case kVK_ANSI_V: text += "V"
        case kVK_ANSI_E: text += "E"
        default: text += "#\(keyCode)"
        }
        return text
    }
}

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

/// The shortcuts Settings offers for the launcher and its screens.
enum LauncherShortcut: String, CaseIterable, Identifiable {
    case off, commandSpace, optionSpace, controlSpace, commandShiftSpace, controlCommandSpace, commandShiftV, optionCommandV, optionCommandE

    var id: Self { self }

    var combo: HotKeyCombo? {
        switch self {
        case .off: nil
        case .commandSpace: .commandSpace
        case .optionSpace: .optionSpace
        case .controlSpace: .controlSpace
        case .commandShiftSpace: .commandShiftSpace
        case .controlCommandSpace: .controlCommandSpace
        case .commandShiftV: .commandShiftV
        case .optionCommandV: .optionCommandV
        case .optionCommandE: .optionCommandE
        }
    }

    var title: String { combo?.title ?? "None" }

    static let forLauncher: [Self] = [.optionSpace, .controlSpace, .commandShiftSpace, .off]
    static let forCenter: [Self] = [.commandSpace, .optionSpace, .controlSpace, .commandShiftSpace, .off]
    static let forClipboard: [Self] = [.optionCommandV, .commandShiftV, .off]
    static let forEmoji: [Self] = [.controlCommandSpace, .optionCommandE, .off]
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
