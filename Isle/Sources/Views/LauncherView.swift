import AppKit
import SwiftUI

/// The launcher tab: a search field, then the screen's rows (or the emoji grid, or the
/// clipboard beside a preview), and the selected row's keys along the bottom. The notch
/// panel takes the keyboard while it shows; NotchController routes arrows, Return and Esc here.
struct LauncherView: View {
    let launcher: LauncherModel

    var body: some View {
        VStack(spacing: 0) {
            searchRow
                .padding(.horizontal, 4)
                .padding(.bottom, 8)
            Rectangle().fill(.white.opacity(0.08)).frame(height: 1)
            Group {
                switch launcher.screen {
                case .emoji: EmojiGrid(launcher: launcher)
                case .clipboard:
                    HStack(spacing: 0) {
                        LauncherList(launcher: launcher)
                            .frame(maxWidth: .infinity)
                        Rectangle().fill(.white.opacity(0.08)).frame(width: 1)
                        ClipPreview(launcher: launcher, entry: launcher.selectedClip)
                            .frame(width: 250)
                    }
                default: LauncherList(launcher: launcher)
                }
            }
            .frame(maxHeight: .infinity)
            Rectangle().fill(.white.opacity(0.08)).frame(height: 1)
            LauncherFooter(launcher: launcher)
                .padding(.top, 7)
        }
    }

    private var searchRow: some View {
        HStack(spacing: 8) {
            if launcher.screen != .root {
                Button { launcher.back() } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.left").font(.system(size: 10, weight: .bold))
                        Text(launcher.screen.title).font(.system(size: 12, weight: .semibold))
                    }
                    .foregroundStyle(.white.opacity(0.85))
                    .padding(.horizontal, 8)
                    .frame(height: 24)
                    .background(Capsule().fill(.white.opacity(0.12)))
                }
                .buttonStyle(.plain)
                .help("Back (Esc)")
            } else {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(.white.opacity(0.5))
            }
            LauncherField(placeholder: launcher.screen.placeholder, text: Binding(get: { launcher.query }, set: { launcher.query = $0 }),
                          focusToken: launcher.focusToken, screen: launcher.screen)
                .accessibilityIdentifier("launcher.field")
            if launcher.isSearchingBtd || launcher.files.isSearching {
                ProgressView().controlSize(.small).tint(.white)
            }
            if launcher.screen == .emoji {
                TonePicker(index: launcher.emoji)
            }
        }
        .frame(height: 30)
    }
}

/// The rows, in sections, with the selection kept in view.
private struct LauncherList: View {
    let launcher: LauncherModel

    var body: some View {
        let sections = launcher.sections
        let selectedID = launcher.selectedRow?.id
        if sections.allSatisfy(\.rows.isEmpty) {
            EmptyLauncher(launcher: launcher)
        } else {
            ScrollViewReader { proxy in
                ScrollView(.vertical, showsIndicators: false) {
                    LazyVStack(alignment: .leading, spacing: 1) {
                        let indices = LauncherSection.startIndices(sections)
                        ForEach(Array(sections.enumerated()), id: \.element.id) { sectionIndex, section in
                            if let title = section.title {
                                Text(title)
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(.white.opacity(0.42))
                                    .padding(.leading, 10)
                                    .padding(.top, sectionIndex == 0 ? 6 : 12)
                                    .padding(.bottom, 3)
                            }
                            ForEach(Array(section.rows.enumerated()), id: \.element.id) { rowIndex, row in
                                let index = indices[sectionIndex] + rowIndex
                                LauncherRowView(row: row, isSelected: row.id == selectedID)
                                    .id(row.id)
                                    .contentShape(Rectangle())
                                    .onTapGesture(count: 2) {
                                        launcher.selection = index
                                        launcher.activate(command: false, option: false)
                                    }
                                    .onTapGesture { launcher.selection = index }
                            }
                        }
                    }
                    .padding(.vertical, 6)
                }
                .onChange(of: selectedID) {
                    guard let selectedID else { return }
                    proxy.scrollTo(selectedID)
                }
            }
        }
    }

}

private struct LauncherRowView: View {
    let row: LauncherRow
    var isSelected: Bool

    var body: some View {
        HStack(spacing: 10) {
            icon
                .frame(width: 22, height: 22)
            VStack(alignment: .leading, spacing: 1) {
                Text(row.title)
                    .font(.system(size: 13.5, weight: row.isUnread ? .semibold : .medium))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                if let subtitle = row.subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.white.opacity(0.5))
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            if row.isUnread {
                Circle().fill(Color.calendarAccent).frame(width: 6, height: 6)
            }
            if let accessory = row.accessory {
                Text(accessory)
                    .font(.system(size: 11.5).monospacedDigit())
                    .foregroundStyle(.white.opacity(0.42))
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 10)
        .frame(height: row.subtitle?.isEmpty == false ? 42 : 34)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(.white.opacity(isSelected ? 0.13 : 0)))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    @ViewBuilder
    private var icon: some View {
        switch row.icon {
        case .image(let image):
            Image(nsImage: image).resizable().interpolation(.high).aspectRatio(contentMode: .fit)
        case .symbol(let name, let tint):
            Image(systemName: name)
                .font(.system(size: name == "circle.fill" ? 8 : 13, weight: .semibold))
                .foregroundStyle(tint.map { Color(nsColor: $0) } ?? .white.opacity(0.75))
                .frame(width: 22, height: 22)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(.white.opacity(name == "circle.fill" ? 0 : 0.08)))
        case .glyph(let text):
            Text(text).font(.system(size: 18))
        case .color(let color):
            RoundedRectangle(cornerRadius: 5, style: .continuous).fill(Color(nsColor: color)).frame(width: 18, height: 18)
        case .check(let done):
            Image(systemName: done ? "checkmark.circle.fill" : "circle")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(done ? .green : .white.opacity(0.55))
        }
    }
}

struct EmptyLauncher: View {
    let launcher: LauncherModel

    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: launcher.screen.symbol)
                .font(.system(size: 22, weight: .medium))
                .foregroundStyle(.white.opacity(0.3))
            Text(message)
                .font(.system(size: 12.5))
                .foregroundStyle(.white.opacity(0.5))
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.horizontal, 40)
    }

    private var message: String {
        let typed = !launcher.query.trimmingCharacters(in: .whitespaces).isEmpty
        switch launcher.screen {
        case .root: return launcher.isSearchingBtd ? "Searching…" : "No results"
        case .clipboard: return typed ? "Nothing copied matches" : "What you copy shows up here"
        case .files:
            if launcher.files.isSearching { return "Searching…" }
            return launcher.query.count < 2 ? "Type at least two letters of a file name" : "No files found"
        case .todos: return typed ? "No todos match" : "Nothing to do. Type to add a todo."
        case .calendar: return typed ? "No events match" : "Nothing in the next week"
        case .mail: return typed ? "No mail matches" : "Inbox zero"
        case .emoji: return "No emoji found"
        }
    }
}

/// The emoji, a grid with recents first; arrows move, Return pastes.
struct EmojiGrid: View {
    let launcher: LauncherModel
    var cell = CGSize(width: 44, height: 40)
    var fontSize: CGFloat = 26

    var body: some View {
        let results = launcher.emojiResults
        let columns = LauncherModel.emojiColumns
        let rows = stride(from: 0, to: results.count, by: columns).map { Array(results[$0..<min($0 + columns, results.count)]) }
        let tone = launcher.emoji.tone
        if results.isEmpty {
            EmptyLauncher(launcher: launcher)
        } else {
            ScrollViewReader { proxy in
                ScrollView(.vertical, showsIndicators: false) {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(Array(rows.enumerated()), id: \.offset) { rowIndex, row in
                            HStack(spacing: 2) {
                                ForEach(Array(row.enumerated()), id: \.element.id) { column, item in
                                    let index = rowIndex * columns + column
                                    Text(item.glyph(tone: tone))
                                        .font(.system(size: fontSize))
                                        .frame(width: cell.width, height: cell.height)
                                        .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                                            .fill(.white.opacity(index == launcher.selection ? 0.16 : 0)))
                                        .help(item.name)
                                }
                            }
                            .id(rowIndex)
                            // One gesture per row, not per emoji: thousands of cells stay light.
                            .contentShape(Rectangle())
                            .gesture(SpatialTapGesture().onEnded { tap in
                                let column = min(Int(tap.location.x / (cell.width + 2)), row.count - 1)
                                launcher.selection = rowIndex * columns + column
                                launcher.activate(command: false, option: false)
                            })
                        }
                    }
                    .padding(.vertical, 8)
                }
                .onChange(of: launcher.selection) { proxy.scrollTo(launcher.selection / columns) }
            }
            .frame(maxWidth: .infinity)
        }
    }
}

struct TonePicker: View {
    let index: EmojiIndex

    var body: some View {
        Menu {
            ForEach(0..<6) { tone in
                Button(["✋ Default", "✋🏻 Light", "✋🏼 Medium light", "✋🏽 Medium", "✋🏾 Medium dark", "✋🏿 Dark"][tone]) { index.tone = tone }
            }
        } label: {
            Text(["✋", "✋🏻", "✋🏼", "✋🏽", "✋🏾", "✋🏿"][min(max(index.tone, 0), 5)]).font(.system(size: 15))
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Skin tone")
    }
}

/// The selected clipboard entry in full.
struct ClipPreview: View {
    let launcher: LauncherModel
    let entry: ClipEntry?

    var body: some View {
        if let entry {
            VStack(alignment: .leading, spacing: 8) {
                ScrollView(.vertical, showsIndicators: false) {
                    switch entry.kind {
                    case .image:
                        if let image = launcher.clipboard.image(for: entry) {
                            Image(nsImage: image).resizable().aspectRatio(contentMode: .fit)
                                .clipShape(RoundedRectangle(cornerRadius: 6))
                        }
                    case .text, .files:
                        Text(entry.text ?? "")
                            .font(.system(size: 11.5, design: entry.kind == .files ? .default : .monospaced))
                            .foregroundStyle(.white.opacity(0.85))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled)
                    }
                }
                VStack(alignment: .leading, spacing: 2) {
                    if let source = entry.source { Text("From \(source)") }
                    Text(entry.copiedAt.formatted(date: .abbreviated, time: .shortened))
                    if entry.kind == .text, let text = entry.text { Text("\(text.count) characters") }
                }
                .font(.system(size: 10.5))
                .foregroundStyle(.white.opacity(0.42))
            }
            .padding(12)
        } else {
            Color.clear
        }
    }
}

/// The keys for the selected row, or a notice.
struct LauncherFooter: View {
    let launcher: LauncherModel

    var body: some View {
        HStack(spacing: 14) {
            if let notice = launcher.notice {
                Label(notice, systemImage: "info.circle")
                    .foregroundStyle(.white.opacity(0.75))
            } else {
                ForEach(Array(hints.enumerated()), id: \.offset) { _, hint in
                    HStack(spacing: 5) {
                        Text(hint.key)
                            .font(.system(size: 10.5, weight: .semibold))
                            .padding(.horizontal, 4)
                            .frame(minWidth: 18, minHeight: 16)
                            .background(RoundedRectangle(cornerRadius: 4).fill(.white.opacity(0.1)))
                        Text(hint.title)
                    }
                }
            }
            Spacer()
            Text(launcher.screen == .root ? "Esc to close" : "Esc to go back")
                .foregroundStyle(.white.opacity(0.35))
        }
        .font(.system(size: 11))
        .foregroundStyle(.white.opacity(0.55))
        .lineLimit(1)
        .padding(.horizontal, 6)
    }

    private var hints: [(key: String, title: String)] {
        if launcher.screen == .emoji {
            return [("↵", "Paste"), ("⌘↵", "Copy")]
        }
        guard let row = launcher.selectedRow else { return [] }
        var hints = [("↵", row.primary.title)]
        if let secondary = row.secondary { hints.append(("⌘↵", secondary.title)) }
        if let tertiary = row.tertiary { hints.append(("⌥↵", tertiary.title)) }
        if launcher.screen == .clipboard { hints.append(("⌘⌫", "Delete")) }
        return hints
    }
}

/// The search field: an NSTextField, since SwiftUI's turns on macOS's auto-complete
/// popup, which covered the rows. It takes focus each time the launcher shows or the
/// screen changes.
struct LauncherField: NSViewRepresentable {
    var placeholder: String
    @Binding var text: String
    var focusToken: Int
    var screen: LauncherScreen
    var fontSize: CGFloat = 17

    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField()
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .systemFont(ofSize: fontSize)
        field.textColor = .white
        field.isAutomaticTextCompletionEnabled = false
        field.contentType = nil
        field.cell?.isScrollable = true
        field.cell?.wraps = false
        field.delegate = context.coordinator
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        context.coordinator.text = $text
        if field.stringValue != text {
            field.stringValue = text
            // Set from outside (Use Answer): keep typing after it, not over it.
            field.currentEditor()?.selectedRange = NSRange(location: (text as NSString).length, length: 0)
        }
        field.placeholderAttributedString = NSAttributedString(string: placeholder, attributes: [
            .foregroundColor: NSColor.white.withAlphaComponent(0.4), .font: NSFont.systemFont(ofSize: fontSize),
        ])
        let key = "\(focusToken)-\(screen.rawValue)"
        guard context.coordinator.focusedFor != key else { return }
        context.coordinator.focusedFor = key
        // After the panel becomes key, which happens as the tab switches.
        Task { @MainActor in
            for _ in 0..<10 {
                if let window = field.window, window.isKeyWindow {
                    window.makeFirstResponder(field)
                    (field.currentEditor() as? NSTextView)?.isAutomaticTextCompletionEnabled = false
                    return
                }
                try? await Task.sleep(for: .milliseconds(30))
            }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(text: $text) }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var text: Binding<String>
        var focusedFor = ""

        init(text: Binding<String>) { self.text = text }

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSTextField else { return }
            text.wrappedValue = field.stringValue
        }

        func controlTextDidBeginEditing(_ notification: Notification) {
            (notification.userInfo?["NSFieldEditor"] as? NSTextView)?.isAutomaticTextCompletionEnabled = false
        }
    }
}
