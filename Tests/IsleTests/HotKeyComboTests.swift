import Carbon.HIToolbox
import Foundation
import Testing
@testable import Isle

@Suite("Hot key settings")
struct HotKeyComboTests {
    private let controlOptionC = HotKeyCombo(keyCode: UInt32(kVK_ANSI_C), modifiers: UInt32(controlKey | optionKey))

    @Test func presetsStillRead() {
        #expect(HotKeyCombo(setting: "optionCommandV") == .optionCommandV)
        #expect(HotKeyCombo(setting: "commandSpace") == .commandSpace)
        #expect(HotKeyCombo(setting: "off") == nil)
        #expect(HotKeyCombo(setting: "") == nil)
        #expect(HotKeyCombo(setting: "key:8") == nil)
        #expect(HotKeyCombo(setting: "key:x:4096") == nil)
    }

    @Test func recordedCombosRoundTrip() {
        let setting = controlOptionC.setting
        #expect(setting == "key:\(kVK_ANSI_C):\(controlKey | optionKey)")
        #expect(HotKeyCombo(setting: setting) == controlOptionC)
        // A recorded combination that's a preset is stored by the preset's name.
        #expect(HotKeyCombo.optionCommandV.setting == "optionCommandV")
    }

    @Test func usableNeedsCommandOptionOrControl() {
        #expect(controlOptionC.isUsable)
        #expect(!HotKeyCombo(keyCode: UInt32(kVK_ANSI_C), modifiers: 0).isUsable)
        #expect(!HotKeyCombo(keyCode: UInt32(kVK_ANSI_C), modifiers: UInt32(shiftKey)).isUsable)
        #expect(HotKeyCombo(keyCode: UInt32(kVK_F5), modifiers: 0).isUsable)
    }

    @Test func titles() {
        #expect(HotKeyCombo.optionCommandV.title == "⌥⌘V")
        #expect(HotKeyCombo.controlSpace.title == "⌃Space")
        #expect(HotKeyCombo(keyCode: UInt32(kVK_F5), modifiers: UInt32(cmdKey)).title == "⌘F5")
        #expect(HotKeyCombo(keyCode: UInt32(kVK_UpArrow), modifiers: UInt32(controlKey)).title == "⌃↑")
        #expect(controlOptionC.title.hasPrefix("⌃⌥"))
    }
}
