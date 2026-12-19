import SwiftUI

/// Settings › Search & Clipboard: the launcher in the center and in the notch, their shortcuts, the clipboard
/// history, and where btd's todos, calendar and mail come from.
struct LauncherPane: View {
    @Bindable var prefs: Preferences
    let launcher: LauncherModel
    let systemHUD: SystemHUD
    @State private var confirmClear = false
    /// A smaller history size that would delete entries, waiting for a yes.
    @State private var pendingLimit: Int?
    @State private var spotlightTakesKey = SystemShortcuts.spotlightTakesCommandSpace

    var body: some View {
        Section {
            ShortcutPicker(selection: $prefs.centerLauncherShortcut, presets: LauncherShortcut.forCenter,
                           others: [prefs.launcherShortcut, prefs.clipboardShortcut, prefs.emojiShortcut], prefs: prefs)
            Picker("Clipboard and Emoji shortcuts open", selection: $prefs.screenShortcutsInCenter) {
                Text("In the notch").tag(false)
                Text("In the center").tag(true)
            }
            .disabled(!prefs.showsCenterLauncher || !prefs.showLauncher)
            if prefs.centerLauncherShortcut == LauncherShortcut.commandSpace.rawValue, spotlightTakesKey {
                LabeledContent {
                    Button("Open Keyboard Settings…") { SystemShortcuts.openKeyboardSettings() }
                } label: {
                    Label("Spotlight still has ⌘Space", systemImage: "exclamationmark.triangle.fill")
                    Text("Turn off “Show Spotlight search” in Keyboard Shortcuts › Spotlight.")
                }
            }
        } header: {
            Text("Search in the Center")
        } footer: {
            Text("The same search, apps, commands, files, clipboard, emoji and btd, in the middle of the screen, larger, with a preview of the selected row and its actions.")
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in
            spotlightTakesKey = SystemShortcuts.spotlightTakesCommandSpace
        }

        Section {
            Toggle("Search in the notch", isOn: $prefs.showLauncher)
            ShortcutPicker(selection: $prefs.launcherShortcut, presets: LauncherShortcut.forLauncher,
                           others: [prefs.centerLauncherShortcut, prefs.clipboardShortcut, prefs.emojiShortcut], prefs: prefs)
            .disabled(!prefs.showLauncher)
            Toggle("List matching files in the search", isOn: $prefs.launcherSearchesFiles)
                .disabled(!prefs.showLauncher)
        } header: {
            Text("Search in the Notch")
        } footer: {
            Text("Finds apps, commands, files and btd's work items, events and mail. Type a command (Clipboard History, Emoji, Files, Todos, Calendar, Mail) and press Return to open it. ↵ runs the selected row, ⌘↵ and ⌥↵ its other actions; Esc clears, goes back, then closes. If a shortcut does nothing, another app may already use it.")
        }

        Section {
            Toggle("Keep clipboard history", isOn: $prefs.clipboardHistory)
            ShortcutPicker(selection: $prefs.clipboardShortcut, presets: LauncherShortcut.forClipboard,
                           others: [prefs.centerLauncherShortcut, prefs.launcherShortcut, prefs.emojiShortcut], prefs: prefs)
            .disabled(!prefs.clipboardHistory || !prefs.anyLauncher)
            Picker("Keep", selection: Binding(
                get: { prefs.clipboardLimit },
                set: { limit in
                    if launcher.clipboard.removedByLimit(limit) > 0 {
                        pendingLimit = limit
                    } else {
                        prefs.clipboardLimit = limit
                    }
                }
            )) {
                ForEach(Set(ClipboardHistory.limits + [prefs.clipboardLimit]).sorted(), id: \.self) {
                    Text("Last \($0)").tag($0)
                }
            }
            .disabled(!prefs.clipboardHistory)
            LabeledContent("Kept", value: "\(launcher.clipboard.entries.count) of \(prefs.clipboardLimit)")
            HStack {
                Spacer()
                Button("Clear History…", role: .destructive) { confirmClear = true }
                    .disabled(launcher.clipboard.entries.allSatisfy(\.pinned))
            }
            PermissionRow(
                title: "Accessibility",
                detail: "Lets \(AppInfo.name) paste what you pick into the app in front. Without it, picking only copies.",
                isGranted: systemHUD.isAccessibilityTrusted,
                grant: { systemHUD.requestAccess() },
                openSettings: { systemHUD.openAccessibilitySettings() }
            )
        } header: {
            Text("Clipboard History")
        } footer: {
            Text("Pick a suggested shortcut or choose Record Shortcut… and press your own, such as ⌃⌥C. Keeps the last \(prefs.clipboardLimit) things you copy (text, images and files) on this Mac only, in Application Support. Passwords that password managers mark as concealed, and anything copied in Keychain Access or Passwords, are never kept. Pinned entries stay until you unpin them.")
        }
        .confirmationDialog("Clear the clipboard history?", isPresented: $confirmClear) {
            Button("Clear History", role: .destructive) { launcher.clipboard.clear() }
        } message: {
            Text("Everything but pinned entries is deleted. This can't be undone.")
        }
        .confirmationDialog(
            "Keep only the last \(pendingLimit ?? 0)?",
            isPresented: Binding(get: { pendingLimit != nil }, set: { if !$0 { pendingLimit = nil } })
        ) {
            Button("Delete Older Entries", role: .destructive) {
                if let pendingLimit { prefs.clipboardLimit = pendingLimit }
                pendingLimit = nil
            }
        } message: {
            let count = pendingLimit.map(launcher.clipboard.removedByLimit) ?? 0
            Text("The \(count) oldest unpinned \(count == 1 ? "entry is" : "entries are") deleted. This can't be undone.")
        }

        Section {
            ShortcutPicker(selection: $prefs.emojiShortcut, presets: LauncherShortcut.forEmoji,
                           others: [prefs.centerLauncherShortcut, prefs.launcherShortcut, prefs.clipboardShortcut], prefs: prefs)
            .disabled(!prefs.anyLauncher)
        } header: {
            Text("Emoji")
        } footer: {
            Text("⌃⌘Space is also macOS's own Character Viewer, and ⇧⌘V is Paste and Match Style in many apps; choosing one here takes it over everywhere.")
        }

        Section {
            let projects = launcher.calendar.plane.projects.filter(\.enabled)
            Picker("New todos go to", selection: Binding(
                get: { prefs.launcherTodoProject ?? projects.first?.id ?? "" },
                set: { prefs.launcherTodoProject = $0.isEmpty ? nil : $0 }
            )) {
                if projects.isEmpty { Text("No projects").tag("") }
                ForEach(projects) { Text("\($0.name) (\($0.identifier))").tag($0.id) }
            }
            .disabled(projects.isEmpty)
            LabeledContent("Mail") {
                switch launcher.mail.access {
                case .allowed: Text(launcher.mail.email ?? "Connected")
                case .notAllowed: Text("The token can't read mail").foregroundStyle(.secondary)
                case .gmailNotConnected: Text("Gmail isn't connected to btd").foregroundStyle(.secondary)
                case .unknown: Text(launcher.calendar.isConnected ? "Checking…" : "Not connected").foregroundStyle(.secondary)
                }
            }
        } header: {
            Text("btd")
        } footer: {
            Text("Todos, Calendar and Mail use the btd connection in Settings › Calendar. Mail needs a token with Mail (read, and write to archive or mark read).")
        }
    }
}
