import AppKit
import BtdKit
import QuickLookThumbnailing
import SwiftUI
import UniformTypeIdentifiers

/// The centered launcher, after tinycast: one quiet glass panel. The search field on top,
/// dense one-line rows under it, and a floating bar at the bottom with the selected row's
/// main action and its ⌘K menu. Clipboard History and Files sit beside a preview with an
/// Information table; the root search works sums, units and time zones out as you type.
struct CenterLauncherView: View {
    let launcher: LauncherModel
    let prefs: Preferences

    var body: some View {
        VStack(spacing: 0) {
            Header(launcher: launcher)
                .frame(height: 52)
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .overlay(alignment: .bottom) {
            BottomBar(launcher: launcher)
                .padding(10)
        }
        .overlay(alignment: .bottomTrailing) {
            if launcher.showsActions {
                ActionsMenu(launcher: launcher)
                    .padding(.trailing, 10)
                    .padding(.bottom, 52)
                    .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .bottomTrailing)))
            }
        }
        .animation(Motion.press, value: launcher.showsActions)
        .frame(width: CenterLauncherController.contentSize.width, height: CenterLauncherController.contentSize.height)
        .glassEffect(.regular.tint(.black.opacity(0.42)), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .padding(CenterLauncherController.margin)
        .environment(\.colorScheme, .dark)
    }

    @ViewBuilder
    private var content: some View {
        switch launcher.screen {
        case .emoji:
            EmojiGrid(launcher: launcher, cell: CGSize(width: 46, height: 40), fontSize: 25)
                .padding(.horizontal, 10)
                .safeAreaPadding(.bottom, 52)
        case .clipboard, .files:
            HStack(spacing: 0) {
                DenseList(launcher: launcher, showsSubtitles: false)
                    .frame(width: 330)
                Rectangle().fill(.white.opacity(0.06)).frame(width: 1)
                    .padding(.bottom, 52)
                DetailPane(launcher: launcher)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        default:
            DenseList(launcher: launcher, showsSubtitles: true)
        }
    }
}

// MARK: Header

private struct Header: View {
    let launcher: LauncherModel

    var body: some View {
        HStack(spacing: 10) {
            if launcher.screen == .root {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(.white.opacity(0.5))
                    .frame(width: 18)
            } else {
                Button { launcher.back() } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.7))
                        .frame(width: 18, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Back (Esc)")
            }
            LauncherField(placeholder: placeholder, text: Binding(get: { launcher.query }, set: { launcher.query = $0 }),
                          focusToken: launcher.focusToken, screen: launcher.screen, fontSize: 17)
                .accessibilityIdentifier("center.field")
            if launcher.isSearchingBtd || launcher.files.isSearching {
                ProgressView().controlSize(.mini).tint(.white)
            }
            accessory
        }
        .padding(.horizontal, 18)
    }

    private var placeholder: String {
        switch launcher.screen {
        case .root: "Search for apps and commands…"
        case .clipboard: "Type to filter entries…"
        default: launcher.screen.placeholder
        }
    }

    @ViewBuilder
    private var accessory: some View {
        switch launcher.screen {
        case .root:
            EmptyView()
        case .clipboard:
            Menu {
                Picker("Type", selection: Binding(get: { launcher.clipFilter }, set: { launcher.clipFilter = $0 })) {
                    ForEach(ClipFilter.allCases) { Label($0.title, systemImage: $0.symbol).tag($0) }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "list.bullet").font(.system(size: 12, weight: .medium))
                    Text(launcher.clipFilter.title).font(.system(size: 13, weight: .medium))
                    Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold))
                }
                .foregroundStyle(.white.opacity(0.75))
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
        case .emoji:
            TonePicker(index: launcher.emoji)
        default:
            HStack(spacing: 6) {
                Image(systemName: launcher.screen.symbol).font(.system(size: 11, weight: .semibold))
                Text(launcher.screen.title).font(.system(size: 12.5, weight: .medium))
            }
            .foregroundStyle(.white.opacity(0.45))
        }
    }
}

// MARK: Rows

/// One-line rows in sections, the selection kept in view above the bottom bar.
private struct DenseList: View {
    let launcher: LauncherModel
    var showsSubtitles: Bool

    var body: some View {
        let sections = launcher.sections
        let selectedID = launcher.selectedRow?.id
        if sections.allSatisfy(\.rows.isEmpty) {
            EmptyLauncher(launcher: launcher)
                .padding(.bottom, 52)
        } else {
            ScrollViewReader { proxy in
                ScrollView(.vertical, showsIndicators: false) {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        let indices = LauncherSection.startIndices(sections)
                        ForEach(Array(sections.enumerated()), id: \.element.id) { sectionIndex, section in
                            if let title = section.title {
                                Text(title)
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(.white.opacity(0.45))
                                    .lineLimit(1)
                                    .padding(.leading, 10)
                                    .padding(.top, sectionIndex == 0 ? 0 : 10)
                                    .padding(.bottom, 5)
                            }
                            ForEach(Array(section.rows.enumerated()), id: \.element.id) { rowIndex, row in
                                let index = indices[sectionIndex] + rowIndex
                                Group {
                                    if row.id == "calculator", let calculation = launcher.calculation {
                                        CalculatorCard(calculation: calculation, isSelected: row.id == selectedID)
                                            .padding(.bottom, 4)
                                    } else {
                                        DenseRow(row: row, isSelected: row.id == selectedID, showsSubtitle: showsSubtitles)
                                    }
                                }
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
                    .padding(.horizontal, 8)
                }
                .safeAreaPadding(.bottom, 54)
                .onChange(of: selectedID) {
                    guard let selectedID else { return }
                    proxy.scrollTo(selectedID)
                }
            }
        }
    }
}

private struct DenseRow: View {
    let row: LauncherRow
    var isSelected: Bool
    var showsSubtitle: Bool

    var body: some View {
        HStack(spacing: 10) {
            RowIcon(icon: row.icon, size: 20)
            Text(row.title)
                .font(.system(size: 13.5, weight: row.isUnread ? .semibold : .regular))
                .foregroundStyle(.white.opacity(0.92))
                .lineLimit(1)
                .layoutPriority(1)
            if showsSubtitle, let subtitle = row.subtitle, !subtitle.isEmpty {
                Text(subtitle)
                    .font(.system(size: 12.5))
                    .foregroundStyle(.white.opacity(0.4))
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            if row.isUnread {
                Circle().fill(Color.calendarAccent).frame(width: 6, height: 6)
            }
            if let accessory = row.accessory {
                Text(accessory)
                    .font(.system(size: 12).monospacedDigit())
                    .foregroundStyle(.white.opacity(0.4))
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 36)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(.white.opacity(isSelected ? 0.1 : 0)))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// The expression and its answer, side by side.
private struct CalculatorCard: View {
    let calculation: Calculation
    var isSelected: Bool

    var body: some View {
        HStack(spacing: 0) {
            side(calculation.left, calculation.leftLabel)
            Image(systemName: "arrow.right")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white.opacity(0.3))
            side(calculation.right, calculation.rightLabel)
        }
        .frame(height: 86)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(.white.opacity(isSelected ? 0.09 : 0.05))
                .strokeBorder(.white.opacity(isSelected ? 0.12 : 0.05), lineWidth: 1)
        )
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(calculation.left) equals \(calculation.right)")
    }

    private func side(_ value: String, _ label: String) -> some View {
        VStack(spacing: 7) {
            Text(value)
                .font(.system(size: 21, weight: .semibold).monospacedDigit())
                .foregroundStyle(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.5)
            Text(label)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(.white.opacity(0.55))
                .lineLimit(1)
                .padding(.horizontal, 7)
                .frame(height: 17)
                .background(Capsule().fill(.white.opacity(0.08)))
        }
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity)
    }
}

// MARK: Preview

/// The selected clipboard entry or file: a preview, then an Information table.
private struct DetailPane: View {
    let launcher: LauncherModel

    var body: some View {
        if let row = launcher.selectedRow {
            VStack(alignment: .leading, spacing: 0) {
                preview(row)
                    .frame(maxWidth: .infinity)
                    .frame(height: 178)
                Text("Information")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.55))
                    .padding(.top, 14)
                    .padding(.bottom, 4)
                let facts = self.facts(row)
                VStack(spacing: 0) {
                    ForEach(Array(facts.enumerated()), id: \.offset) { index, fact in
                        if index > 0 { Rectangle().fill(.white.opacity(0.06)).frame(height: 1) }
                        HStack(spacing: 12) {
                            Text(fact.label)
                                .foregroundStyle(.white.opacity(0.5))
                            Spacer(minLength: 8)
                            if let icon = fact.icon {
                                Image(nsImage: icon).resizable().frame(width: 15, height: 15)
                            }
                            Text(fact.value)
                                .foregroundStyle(.white.opacity(0.88))
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        .font(.system(size: 12))
                        .frame(height: 29)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 54)
            .id(row.id)
        } else {
            Color.clear
        }
    }

    @ViewBuilder
    private func preview(_ row: LauncherRow) -> some View {
        if launcher.screen == .clipboard, let entry = launcher.selectedClip {
            switch ClipLook(entry) {
            case .image:
                if let image = launcher.clipboard.image(for: entry) {
                    Image(nsImage: image).resizable().aspectRatio(contentMode: .fit)
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .shadow(color: .black.opacity(0.3), radius: 6, y: 2)
                }
            case .color(let color, let hex):
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color(nsColor: color))
                    .overlay(alignment: .bottomLeading) {
                        Text(hex).font(.system(size: 13, weight: .semibold).monospaced())
                            .foregroundStyle((color.usingColorSpace(.sRGB)?.brightnessComponent ?? 0.5) > 0.6 ? .black.opacity(0.7) : .white.opacity(0.9))
                            .padding(12)
                    }
                    .padding(.vertical, 8)
            case .files(let urls):
                if let url = urls.first { FileThumbnail(url: url, fallback: row.icon, maxSize: CGSize(width: 340, height: 170)) }
            case .text, .link:
                ScrollView(.vertical, showsIndicators: false) {
                    Text(entry.text ?? "")
                        .font(.system(size: 12.5))
                        .foregroundStyle(.white.opacity(0.85))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                        .padding(12)
                }
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.white.opacity(0.04)))
                .padding(.top, 6)
            }
        } else if let url = row.previewURL {
            FileThumbnail(url: url, fallback: row.icon, maxSize: CGSize(width: 340, height: 170))
        } else {
            RowIcon(icon: row.icon, size: 64)
        }
    }

    private struct Fact {
        var label: String
        var value: String
        var icon: NSImage?
    }

    private func facts(_ row: LauncherRow) -> [Fact] {
        if launcher.screen == .clipboard, let entry = launcher.selectedClip {
            return clipFacts(entry)
        }
        var facts: [Fact] = []
        if let url = row.previewURL {
            let home = FileManager.default.homeDirectoryForCurrentUser.path
            facts.append(Fact(label: "Path", value: url.path.replacingOccurrences(of: home, with: "~")))
        }
        facts += (row.details?() ?? []).map { Fact(label: $0.label, value: $0.value) }
        return facts
    }

    private func clipFacts(_ entry: ClipEntry) -> [Fact] {
        var facts: [Fact] = []
        if let source = entry.source {
            let app = launcher.apps.apps.first { $0.name == source }
            facts.append(Fact(label: "Source", value: source, icon: app.map { launcher.apps.icon(for: $0) }))
        }
        let look = ClipLook(entry)
        switch look {
        case .text, .link:
            let text = entry.text ?? ""
            if case .link(let url) = look {
                facts.append(Fact(label: "Type", value: "Link"))
                if let host = url.host() { facts.append(Fact(label: "Site", value: host)) }
            } else {
                facts.append(Fact(label: "Type", value: "Text"))
            }
            facts.append(Fact(label: "Characters", value: text.count.formatted()))
            let words = text.split { $0.isWhitespace || $0.isNewline }.count
            facts.append(Fact(label: "Words", value: words.formatted()))
        case .color(let color, let hex):
            facts.append(Fact(label: "Type", value: "Color"))
            facts.append(Fact(label: "Hex", value: hex))
            if let rgb = color.usingColorSpace(.sRGB) {
                let parts = [rgb.redComponent, rgb.greenComponent, rgb.blueComponent].map { String(Int(($0 * 255).rounded())) }
                facts.append(Fact(label: "RGB", value: parts.joined(separator: ", ")))
            }
        case .image:
            let url = entry.imageFile.map { ClipboardHistory.folder.appendingPathComponent($0) }
            let type = url.flatMap { UTType(filenameExtension: $0.pathExtension)?.localizedDescription } ?? "Image"
            facts.append(Fact(label: "Type", value: type.prefix(1).uppercased() + type.dropFirst()))
            if let image = launcher.clipboard.image(for: entry), let rep = image.representations.first {
                facts.append(Fact(label: "Dimensions", value: "\(rep.pixelsWide) × \(rep.pixelsHigh)"))
            }
            if let url, let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize {
                facts.append(Fact(label: "Size", value: ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file)))
            }
        case .files(let urls):
            let home = FileManager.default.homeDirectoryForCurrentUser.path
            if let url = urls.first {
                let values = try? url.resourceValues(forKeys: [.localizedTypeDescriptionKey, .fileSizeKey])
                facts.append(Fact(label: "Type", value: urls.count > 1 ? "\(urls.count) files" : values?.localizedTypeDescription ?? "File"))
                facts.append(Fact(label: "Path", value: url.path.replacingOccurrences(of: home, with: "~")))
                if urls.count == 1, let size = values?.fileSize {
                    facts.append(Fact(label: "Size", value: ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file)))
                }
            }
        }
        facts.append(Fact(label: "Copied", value: Self.copied(entry.copiedAt)))
        return facts
    }

    /// "Today at 15:22:52".
    private static func copied(_ date: Date) -> String {
        let time = date.formatted(date: .omitted, time: .standard)
        let day = LauncherModel.dayTitle(DayKey.string(for: date)) ?? date.formatted(date: .abbreviated, time: .omitted)
        return day + " at " + time
    }
}

/// A file's Quick Look thumbnail (a photo, a PDF's first page), or its icon while that
/// loads or when there's none.
private struct FileThumbnail: View {
    let url: URL
    let fallback: LauncherIcon
    var maxSize: CGSize
    @State private var thumbnail: NSImage?

    var body: some View {
        Group {
            if let thumbnail {
                Image(nsImage: thumbnail)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .shadow(color: .black.opacity(0.3), radius: 6, y: 2)
                    .frame(maxWidth: maxSize.width, maxHeight: maxSize.height)
            } else {
                RowIcon(icon: fallback, size: 64)
            }
        }
        .task(id: url) {
            thumbnail = nil
            let request = QLThumbnailGenerator.Request(fileAt: url, size: maxSize, scale: 2, representationTypes: .thumbnail)
            guard let representation = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request),
                  !Task.isCancelled else { return }
            thumbnail = representation.nsImage
        }
    }
}

// MARK: Bottom bar

/// The menu of screens on the left; the selected row's main action and ⌘K on the right.
private struct BottomBar: View {
    let launcher: LauncherModel

    var body: some View {
        HStack(spacing: 10) {
            Menu {
                ForEach(launcher.commandScreens, id: \.self) { screen in
                    Button { launcher.prepare(screen) } label: { Label(screen.title, systemImage: screen.symbol) }
                }
                Divider()
                Button("Search Settings…") {
                    launcher.close()
                    launcher.openSettingsPane(.launcher)
                }
            } label: {
                Image(systemName: "line.3.horizontal")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.7))
                    .frame(width: 32, height: 32)
                    .background(BarBackground(shape: Circle()))
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Commands")
            Spacer(minLength: 0)
            if let notice = launcher.notice {
                Text(notice)
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.7))
                    .lineLimit(1)
                    .transition(.opacity)
            }
            let entries = launcher.actionEntries
            if let primary = entries.first {
                HStack(spacing: 0) {
                    Button { primary.action.run() } label: {
                        HStack(spacing: 8) {
                            Text(primary.action.title)
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(.white)
                                .lineLimit(1)
                            Keycaps(shortcut: "↵")
                        }
                        .padding(.leading, 14)
                        .padding(.trailing, 10)
                        .frame(maxHeight: .infinity)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    if entries.count > 1 {
                        Rectangle().fill(.white.opacity(0.12)).frame(width: 1, height: 14)
                        Button { launcher.showsActions.toggle() } label: {
                            HStack(spacing: 8) {
                                Text("Actions")
                                    .font(.system(size: 12.5, weight: .medium))
                                    .foregroundStyle(.white.opacity(0.7))
                                Keycaps(shortcut: "⌘K")
                            }
                            .padding(.leading, 10)
                            .padding(.trailing, 12)
                            .frame(maxHeight: .infinity)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .frame(height: 32)
                .background(BarBackground(shape: Capsule()))
            }
        }
        .animation(Motion.standard, value: launcher.notice)
    }
}

/// The ⌘K menu: every action of the selected row, with its keys.
private struct ActionsMenu: View {
    let launcher: LauncherModel

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            if let title = launcher.selectedRow?.title, launcher.screen != .emoji {
                Text(title)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.45))
                    .lineLimit(1)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
            }
            ForEach(Array(launcher.actionEntries.enumerated()), id: \.element.id) { index, entry in
                HStack {
                    Text(entry.action.title)
                        .font(.system(size: 13))
                        .foregroundStyle(entry.isDestructive ? Color(nsColor: .systemRed) : .white.opacity(0.92))
                        .lineLimit(1)
                    Spacer(minLength: 12)
                    Keycaps(shortcut: entry.shortcut)
                }
                .padding(.horizontal, 10)
                .frame(height: 30)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(.white.opacity(index == launcher.actionSelection ? 0.1 : 0)))
                .contentShape(Rectangle())
                .onTapGesture {
                    launcher.actionSelection = index
                    launcher.runSelectedAction()
                }
            }
        }
        .padding(6)
        .frame(width: 270)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color(white: 0.13).opacity(0.97))
                .strokeBorder(.white.opacity(0.1), lineWidth: 1)
                .shadow(color: .black.opacity(0.4), radius: 16, y: 6)
        )
    }
}

private struct BarBackground<S: Shape>: View {
    let shape: S

    var body: some View {
        shape.fill(Color(white: 0.17).opacity(0.94))
            .overlay(shape.stroke(.white.opacity(0.1), lineWidth: 1))
            .shadow(color: .black.opacity(0.3), radius: 8, y: 3)
    }
}

/// "⌘K" as two keys, "↵" as one.
private struct Keycaps: View {
    let shortcut: String

    var body: some View {
        HStack(spacing: 3) {
            ForEach(Array(keys.enumerated()), id: \.offset) { _, key in
                Text(key)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.white.opacity(0.65))
                    .frame(minWidth: 18, minHeight: 18)
                    .padding(.horizontal, key.count > 1 ? 3 : 0)
                    .background(RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(.white.opacity(0.18), lineWidth: 1))
            }
        }
    }

    /// Modifiers apart, the last key on its own.
    private var keys: [String] {
        var keys: [String] = []
        var rest = Substring(shortcut)
        while let first = rest.first, "⌘⌥⌃⇧".contains(first), rest.count > 1 {
            keys.append(String(first))
            rest = rest.dropFirst()
        }
        keys.append(String(rest))
        return keys
    }
}

// MARK: Pieces

private struct RowIcon: View {
    let icon: LauncherIcon
    let size: CGFloat

    var body: some View {
        switch icon {
        case .image(let image):
            Image(nsImage: image).resizable().interpolation(.high).aspectRatio(contentMode: .fit)
                .frame(width: size, height: size)
        case .symbol(let name, let tint):
            let dot = name == "circle.fill"
            Image(systemName: name)
                .font(.system(size: dot ? size * 0.36 : size * 0.52, weight: .medium))
                .foregroundStyle(tint.map { Color(nsColor: $0) } ?? .white.opacity(0.7))
                .frame(width: size, height: size)
                .background(RoundedRectangle(cornerRadius: size * 0.24, style: .continuous).fill(.white.opacity(dot ? 0 : 0.08)))
        case .glyph(let text):
            Text(text).font(.system(size: size * 0.8)).frame(width: size, height: size)
        case .color(let color):
            RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
                .fill(Color(nsColor: color))
                .frame(width: size, height: size)
        case .check(let done):
            Image(systemName: done ? "checkmark.circle.fill" : "circle")
                .font(.system(size: size * 0.75, weight: .medium))
                .foregroundStyle(done ? .green : .white.opacity(0.55))
                .frame(width: size, height: size)
        }
    }
}
