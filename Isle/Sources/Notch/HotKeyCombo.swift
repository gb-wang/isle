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
        return text + Self.keyName(keyCode)
    }
}

extension HotKeyCombo {
    /// A shortcut setting's value: one of `LauncherShortcut`'s names, or a recorded
    /// combination as "key:<key code>:<Carbon modifiers>". None for "off" or anything else.
    init?(setting: String) {
        if let preset = LauncherShortcut(rawValue: setting) {
            guard let combo = preset.combo else { return nil }
            self = combo
            return
        }
        let parts = setting.split(separator: ":")
        guard parts.count == 3, parts[0] == "key", let code = UInt32(parts[1]), let modifiers = UInt32(parts[2]) else {
            return nil
        }
        self.init(keyCode: code, modifiers: modifiers)
    }

    /// The value to store: a preset's name when it is one, so older builds still read it.
    var setting: String {
        LauncherShortcut.allCases.first { $0.combo == self }?.rawValue ?? "key:\(keyCode):\(modifiers)"
    }

    /// The key and modifiers of a key press.
    init(event: NSEvent) {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        var modifiers = 0
        if flags.contains(.command) { modifiers |= cmdKey }
        if flags.contains(.option) { modifiers |= optionKey }
        if flags.contains(.control) { modifiers |= controlKey }
        if flags.contains(.shift) { modifiers |= shiftKey }
        self.init(keyCode: UInt32(event.keyCode), modifiers: UInt32(modifiers))
    }

    /// Whether it can be a global shortcut: it needs ⌘, ⌥ or ⌃ (⇧ alone would swallow
    /// typing), except on a function key.
    var isUsable: Bool {
        modifiers & UInt32(cmdKey | optionKey | controlKey) != 0 || Self.functionKeys.contains(Int(keyCode))
    }

    private static let functionKeys: [Int] = [
        kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10,
        kVK_F11, kVK_F12, kVK_F13, kVK_F14, kVK_F15, kVK_F16, kVK_F17, kVK_F18, kVK_F19, kVK_F20,
    ]

    /// The key's name as macOS menus show it: symbols for the special keys, and for the
    /// rest the character the current keyboard layout puts on it.
    static func keyName(_ keyCode: UInt32) -> String {
        let code = Int(keyCode)
        if let index = functionKeys.firstIndex(of: code) { return "F\(index + 1)" }
        switch code {
        case kVK_Space: return "Space"
        case kVK_Return: return "↩"
        case kVK_ANSI_KeypadEnter: return "⌤"
        case kVK_Tab: return "⇥"
        case kVK_Delete: return "⌫"
        case kVK_ForwardDelete: return "⌦"
        case kVK_Escape: return "⎋"
        case kVK_LeftArrow: return "←"
        case kVK_RightArrow: return "→"
        case kVK_UpArrow: return "↑"
        case kVK_DownArrow: return "↓"
        case kVK_Home: return "↖"
        case kVK_End: return "↘"
        case kVK_PageUp: return "⇞"
        case kVK_PageDown: return "⇟"
        default: return layoutCharacter(keyCode) ?? "#\(keyCode)"
        }
    }

    /// The character the keyboard layout (not an input method such as Pinyin) types on the key.
    private static func layoutCharacter(_ keyCode: UInt32) -> String? {
        for source in [TISCopyCurrentKeyboardLayoutInputSource(), TISCopyCurrentASCIICapableKeyboardLayoutInputSource()] {
            guard let source = source?.takeRetainedValue(),
                  let pointer = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { continue }
            let data = Unmanaged<CFData>.fromOpaque(pointer).takeUnretainedValue() as Data
            var deadKeys: UInt32 = 0
            var chars = [UniChar](repeating: 0, count: 4)
            var length = 0
            let status = data.withUnsafeBytes { raw -> OSStatus in
                guard let layout = raw.bindMemory(to: UCKeyboardLayout.self).baseAddress else { return OSStatus(paramErr) }
                return UCKeyTranslate(layout, UInt16(keyCode), UInt16(kUCKeyActionDisplay), 0, UInt32(LMGetKbdType()),
                                      OptionBits(kUCKeyTranslateNoDeadKeysBit), &deadKeys, chars.count, &length, &chars)
            }
            let text = String(utf16CodeUnits: chars, count: length).trimmingCharacters(in: .whitespacesAndNewlines)
            if status == noErr, !text.isEmpty { return text.uppercased() }
        }
        return nil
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
