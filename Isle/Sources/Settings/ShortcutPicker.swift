import AppKit
import Carbon.HIToolbox
import SwiftUI

/// A shortcut setting: a few suggested combinations, the one recorded (if it's none of them),
/// None, and Record Shortcut…, which takes the next key press with ⌘, ⌥ or ⌃ held.
/// While it records, Isle's own shortcuts let go of their keys, so pressing one records it
/// instead of opening the launcher. Esc stops recording; Delete sets None.
struct ShortcutPicker: View {
    var title = "Shortcut"
    @Binding var selection: String
    let presets: [LauncherShortcut]
    /// The other shortcut settings, so one combination isn't given to two of them.
    var others: [String] = []
    let prefs: Preferences

    @State private var monitor: Any?
    @State private var rejected: String?

    private static let record = "record"

    private var isRecording: Bool { monitor != nil }

    var body: some View {
        Picker(selection: Binding(
            get: { isRecording ? Self.record : selection },
            set: { value in
                if value == Self.record {
                    startRecording()
                } else {
                    stopRecording()
                    selection = value
                }
            }
        )) {
            ForEach(presets.filter { $0 != .off }) { Text($0.title).tag($0.rawValue) }
            if let custom = HotKeyCombo(setting: selection), !presets.contains(where: { $0.rawValue == selection }) {
                Text(custom.title).tag(selection)
            }
            Text(LauncherShortcut.off.title).tag(LauncherShortcut.off.rawValue)
            Divider()
            Text(isRecording ? "Type a Shortcut…" : "Record Shortcut…").tag(Self.record)
        } label: {
            Text(title)
            if isRecording {
                Text(rejected ?? "Press keys with ⌘, ⌥ or ⌃. Esc cancels, Delete clears.")
            }
        }
        .onDisappear { stopRecording() }
    }

    private func startRecording() {
        guard monitor == nil else { return }
        rejected = nil
        prefs.isRecordingShortcut = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            handle(event)
            return nil
        }
    }

    private func stopRecording() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        rejected = nil
        if prefs.isRecordingShortcut { prefs.isRecordingShortcut = false }
    }

    private func handle(_ event: NSEvent) {
        let combo = HotKeyCombo(event: event)
        if combo.modifiers == 0 {
            switch Int(combo.keyCode) {
            case kVK_Escape:
                stopRecording()
                return
            case kVK_Delete, kVK_ForwardDelete:
                stopRecording()
                selection = LauncherShortcut.off.rawValue
                return
            default: break
            }
        }
        guard combo.isUsable else {
            rejected = "\(combo.title) needs ⌘, ⌥ or ⌃ as well."
            NSSound.beep()
            return
        }
        if others.contains(where: { HotKeyCombo(setting: $0) == combo }) {
            rejected = "\(combo.title) is already another Isle shortcut."
            NSSound.beep()
            return
        }
        stopRecording()
        selection = combo.setting
    }
}
