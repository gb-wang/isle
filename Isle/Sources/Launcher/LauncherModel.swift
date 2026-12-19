import AppKit
import BtdKit
import Observation

/// What the launcher lists: the root search, or one of its screens.
enum LauncherScreen: String, CaseIterable {
    case root, clipboard, emoji, files, todos, calendar, mail

    var title: String {
        switch self {
        case .root: "Search"
        case .clipboard: "Clipboard History"
        case .emoji: "Emoji"
        case .files: "Files"
        case .todos: "Todos"
        case .calendar: "Calendar"
        case .mail: "Mail"
        }
    }

    var placeholder: String {
        switch self {
        case .root: "Search apps, files, btd and commands"
        case .clipboard: "Search what you copied"
        case .emoji: "Search emoji"
        case .files: "Search files by name"
        case .todos: "Filter todos, or type a new one"
        case .calendar: "Filter events"
        case .mail: "Filter the inbox"
        }
    }

    var symbol: String {
        switch self {
        case .root: "magnifyingglass"
        case .clipboard: "doc.on.clipboard"
        case .emoji: "face.smiling"
        case .files: "doc.text.magnifyingglass"
        case .todos: "checklist"
        case .calendar: "calendar"
        case .mail: "envelope"
        }
    }

    /// Other names it's found by in the root search.
    var aliases: [String] {
        switch self {
        case .root: []
        case .clipboard: ["Clipboard", "Paste", "Copied", "History"]
        case .emoji: ["Search Emoji", "Emoji Picker", "Smiley"]
        case .files: ["Search Files", "Find File", "Documents"]
        case .todos: ["Todo List", "Tasks", "Work Items", "btd"]
        case .calendar: ["Events", "Agenda", "Schedule", "btd"]
        case .mail: ["Inbox", "Gmail", "Email", "btd"]
        }
    }
}

/// How a row looks on the left.
enum LauncherIcon {
    case image(NSImage)
    case symbol(String, tint: NSColor? = nil)
    case glyph(String)
    case check(done: Bool)
    /// A swatch: a copied "#9452FF".
    case color(NSColor)
}

/// One row of the launcher, with what Return, ⌘Return and ⌥Return do.
struct LauncherRow: Identifiable {
    struct Action {
        var title: String
        var run: () -> Void
    }

    var id: String
    var title: String
    var subtitle: String?
    var icon: LauncherIcon
    /// Shown at the right, like a time or "Command".
    var accessory: String?
    var primary: Action
    var secondary: Action?
    var tertiary: Action?
    var isUnread = false
    /// Facts for the centered launcher's preview (where, version, size), read only for
    /// the selected row.
    var details: (() -> [(label: String, value: String)])?
    /// A file the preview shows a Quick Look thumbnail of.
    var previewURL: URL?
}

/// The facts a row's preview lists for a file or an app on disk.
enum FileDetails {
    static func of(_ url: URL, isApp: Bool) -> [(label: String, value: String)] {
        var facts: [(label: String, value: String)] = []
        if isApp {
            // A file's row says where already, as its subtitle.
            let home = FileManager.default.homeDirectoryForCurrentUser.path
            facts.append(("Where", url.deletingLastPathComponent().path.replacingOccurrences(of: home, with: "~")))
            let info = Bundle(url: url)?.infoDictionary
            if let version = info?["CFBundleShortVersionString"] as? String { facts.append(("Version", version)) }
            if let id = info?["CFBundleIdentifier"] as? String { facts.append(("Bundle ID", id)) }
        } else {
            let values = try? url.resourceValues(forKeys: [.localizedTypeDescriptionKey, .fileSizeKey, .isDirectoryKey,
                                                           .contentModificationDateKey, .creationDateKey])
            if let kind = values?.localizedTypeDescription { facts.append(("Kind", kind)) }
            if values?.isDirectory != true, let size = values?.fileSize {
                facts.append(("Size", ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file)))
            }
            if let date = values?.contentModificationDate { facts.append(("Modified", date.formatted(date: .abbreviated, time: .shortened))) }
            if let date = values?.creationDate { facts.append(("Created", date.formatted(date: .abbreviated, time: .shortened))) }
        }
        return facts
    }
}

struct LauncherSection: Identifiable {
    var title: String?
    var rows: [LauncherRow]
    var id: String { title ?? "_" }

    /// Where each section's rows start in the flat list the selection counts through.
    static func startIndices(_ sections: [LauncherSection]) -> [Int] {
        var result: [Int] = []
        var total = 0
        for section in sections {
            result.append(total)
            total += section.rows.count
        }
        return result
    }
}

/// The launcher in the notch: Raycast-style search over apps, files, the clipboard
/// history, emoji and btd's todos, calendar and mail. The root search finds apps, commands
/// and btd's own search; a command opens its screen. Esc clears the field, then goes back
/// a screen, then closes; Backspace in an empty field goes back too.
@Observable
final class LauncherModel {
    let apps = AppIndex()
    let files = FileSearch()
    let clipboard: ClipboardHistory
    let emoji = EmojiIndex()
    let calendar: BtdCalendar
    let mail: BtdMail
    let prefs: Preferences

    private(set) var stack: [LauncherScreen] = [.root]
    var query = "" {
        didSet {
            guard query != oldValue else { return }
            selection = 0
            showsActions = false
            queryChanged()
        }
    }
    var selection = 0 {
        didSet { if selection != oldValue { showsActions = false } }
    }
    /// Shown in the middle of the screen rather than in the notch: the empty search lists
    /// every app, as tinycast does.
    var isCentered = false
    /// Clipboard History shows only this kind.
    var clipFilter = ClipFilter.all {
        didSet { selection = 0 }
    }
    /// The ⌘K menu of the selected row's actions, and which one is picked.
    var showsActions = false {
        didSet { if showsActions != oldValue { actionSelection = 0 } }
    }
    var actionSelection = 0
    /// Bumped each time the launcher shows, so the field takes focus.
    private(set) var focusToken = 0
    /// btd's search for the root query.
    private(set) var btdResults: [BtdSearchResult] = []
    private(set) var isSearchingBtd = false
    /// The last thing that went wrong, shown under the field for a moment.
    var notice: String?

    /// Closes the notch; `paste` says a paste follows, so the app in front gets the keyboard back.
    @ObservationIgnored var close: () -> Void = {}
    /// Opens the notch's full calendar on an event.
    @ObservationIgnored var showEvent: (CalendarEvent) -> Void = { _ in }
    /// Sets the output volume, in percent, for "Set Volume to 25%".
    @ObservationIgnored var setVolume: ((Int) -> Void)?
    @ObservationIgnored private var btdTask: Task<Void, Never>?
    @ObservationIgnored private var noticeTask: Task<Void, Never>?

    /// Emoji per row in the grid; the arrow keys move by this much up and down.
    static let emojiColumns = 15

    init(prefs: Preferences, clipboard: ClipboardHistory, calendar: BtdCalendar, mail: BtdMail) {
        self.prefs = prefs
        self.clipboard = clipboard
        self.calendar = calendar
        self.mail = mail
    }

    var screen: LauncherScreen { stack.last ?? .root }

    // MARK: Showing

    func prepare(_ screen: LauncherScreen = .root) {
        stack = screen == .root ? [.root] : [.root, screen]
        query = ""
        selection = 0
        clipFilter = .all
        showsActions = false
        btdResults = []
        focusToken += 1
        apps.refresh()
        entered(screen)
    }

    func push(_ screen: LauncherScreen) {
        stack.append(screen)
        query = ""
        selection = 0
        entered(screen)
    }

    private func entered(_ screen: LauncherScreen) {
        switch screen {
        case .emoji: emoji.load()
        case .mail: Task { await mail.refresh() }
        case .todos, .calendar: Task { await calendar.refresh() }
        case .files, .root, .clipboard: break
        }
    }

    /// Esc: clears the field, else goes back a screen. False when there's nothing left, so the notch closes.
    func escape() -> Bool {
        if !query.isEmpty {
            query = ""
            return true
        }
        return back()
    }

    @discardableResult
    func back() -> Bool {
        guard stack.count > 1 else { return false }
        stack.removeLast()
        query = ""
        selection = 0
        return true
    }

    func hidden() {
        files.stop()
        btdTask?.cancel()
    }

    private func queryChanged() {
        switch screen {
        case .root:
            files.search(prefs.launcherSearchesFiles && query.count >= 3 ? query : "")
            searchBtd()
        case .files:
            files.search(query)
        default:
            break
        }
    }

    private func searchBtd() {
        btdTask?.cancel()
        let text = query.trimmingCharacters(in: .whitespaces)
        guard text.count >= 2, calendar.http != nil else {
            btdResults = []
            isSearchingBtd = false
            return
        }
        isSearchingBtd = true
        btdTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled, let self else { return }
            let results = (try? await self.mail.search(text, limit: 8)) ?? []
            guard !Task.isCancelled, self.query.trimmingCharacters(in: .whitespaces) == text else { return }
            self.btdResults = results
            self.isSearchingBtd = false
        }
    }

    func say(_ text: String) {
        notice = text
        noticeTask?.cancel()
        noticeTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled else { return }
            self?.notice = nil
        }
    }

    // MARK: Rows

    var sections: [LauncherSection] {
        switch screen {
        case .root: rootSections
        case .clipboard: clipboardSections
        case .files: [LauncherSection(title: nil, rows: files.results.map(fileRow))]
        case .todos: todoSections
        case .calendar: eventSections
        case .mail: mailSections
        case .emoji: []
        }
    }

    var rows: [LauncherRow] { sections.flatMap(\.rows) }

    /// The emoji the grid shows, recents first while nothing is typed.
    var emojiResults: [Emoji] {
        guard query.isEmpty else { return emoji.search(query) }
        let recents = emoji.recents
        let seen = Set(recents.map(\.glyph))
        return recents + emoji.all.filter { !seen.contains($0.glyph) }
    }

    var selectedRow: LauncherRow? {
        let rows = rows
        return rows.indices.contains(selection) ? rows[selection] : nil
    }

    var selectedClip: ClipEntry? {
        guard screen == .clipboard else { return nil }
        let clips = filteredClips
        return clips.indices.contains(selection) ? clips[selection] : nil
    }

    /// The screens there's a command for: Clipboard History only while it's kept, btd's while connected.
    var commandScreens: [LauncherScreen] {
        LauncherScreen.allCases.filter { screen in
            switch screen {
            case .root: false
            case .clipboard: prefs.clipboardHistory
            case .todos, .calendar: calendar.isConnected
            case .mail: calendar.isConnected && mail.access != .notAllowed
            case .emoji, .files: true
            }
        }
    }

    private func commandRow(_ screen: LauncherScreen) -> LauncherRow {
        LauncherRow(
            id: "command:" + screen.rawValue, title: screen.title, subtitle: commandSubtitle(screen),
            icon: .symbol(screen.symbol), accessory: "Command",
            primary: .init(title: "Open") { [weak self] in self?.push(screen) }
        )
    }

    private func commandSubtitle(_ screen: LauncherScreen) -> String? {
        switch screen {
        case .clipboard:
            return clipboard.entries.first.map { $0.preview }
        case .todos:
            let today = DayKey.string(for: .now)
            let open = calendar.plane.items.filter(\.isOpen)
            let due = open.count { ($0.due ?? "9999") <= today }
            return due > 0 ? "\(due) due today or overdue" : "\(open.count) open"
        case .calendar:
            guard let next = upcomingEvents.first(where: { ($0.endDate ?? .distantPast) > .now }) else { return "Nothing coming up" }
            return "Next: " + next.title + " · " + Self.when(next)
        case .mail:
            if mail.access == .gmailNotConnected { return "Connect Gmail in btd" }
            return mail.unread > 0 ? "\(mail.unread) unread" : "Inbox zero"
        default:
            return nil
        }
    }

    private var rootSections: [LauncherSection] {
        let text = query.trimmingCharacters(in: .whitespaces)
        if text.isEmpty {
            let commands = LauncherSection(title: "Commands", rows: commandScreens.map(commandRow))
            guard isCentered else {
                var sections = [commands]
                let recent = frequentApps
                if !recent.isEmpty { sections.append(LauncherSection(title: "Recent apps", rows: recent.map(appRow))) }
                return sections
            }
            // As tinycast: the apps you use, then everything there is.
            let suggested = frequentApps.isEmpty ? runningApps : frequentApps
            var sections: [LauncherSection] = []
            if !suggested.isEmpty { sections.append(LauncherSection(title: "Suggestions", rows: suggested.map(appRow))) }
            sections.append(commands)
            sections.append(LauncherSection(title: "Applications", rows: apps.apps.map(appRow)))
            return sections
        }

        var scored: [(LauncherRow, Double)] = []
        for app in apps.apps {
            guard let score = FuzzyMatch.best(text, in: [app.name, app.url.deletingPathExtension().lastPathComponent] + app.aliases) else { continue }
            scored.append((appRow(app), score + log2(Double(apps.launchCount(app)) + 1) * 1.5))
        }
        for screen in commandScreens {
            guard let score = FuzzyMatch.best(text, in: [screen.title] + screen.aliases) else { continue }
            scored.append((commandRow(screen), score + 1))
        }
        let top = systemRows(text) + scored.sorted { $0.1 > $1.1 }.prefix(12).map(\.0)

        let calculation = self.calculation
        var sections: [LauncherSection] = []
        if let calculation { sections.append(LauncherSection(title: "Calculator", rows: [calculatorRow(calculation)])) }
        if !top.isEmpty { sections.append(LauncherSection(title: "Results", rows: Array(top))) }
        // A sum or a conversion isn't looked up in btd or among files.
        if calculation == nil, !btdResults.isEmpty { sections.append(LauncherSection(title: "btd", rows: btdResults.map(btdRow))) }
        if calculation == nil, prefs.launcherSearchesFiles, text.count >= 3, !files.results.isEmpty {
            sections.append(LauncherSection(title: "Files", rows: files.results.prefix(5).map(fileRow)))
        }
        sections.append(LauncherSection(title: "Use “\(text)” with…", rows: fallbackRows(text)))
        return sections
    }

    /// The apps opened most from the launcher.
    private var frequentApps: [LaunchableApp] {
        Array(apps.apps.filter { apps.launchCount($0) > 0 }.sorted { apps.launchCount($0) > apps.launchCount($1) }.prefix(5))
    }

    /// Before anything's been opened from here: the apps that are running.
    private var runningApps: [LaunchableApp] {
        let running = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular && $0.processIdentifier != getpid() }
        let ids = Set(running.compactMap(\.bundleIdentifier))
        return Array(apps.apps.filter { $0.bundleID.map(ids.contains) ?? false }.prefix(5))
    }

    /// The root query worked out: arithmetic, units, pixels, time zones.
    var calculation: Calculation? {
        guard screen == .root else { return nil }
        return Calculator.evaluate(query)
    }

    private func calculatorRow(_ calculation: Calculation) -> LauncherRow {
        LauncherRow(
            id: "calculator", title: calculation.left + " = " + calculation.right,
            subtitle: calculation.leftLabel + " → " + calculation.rightLabel,
            icon: .symbol("equal.square"), accessory: "Calculator",
            primary: .init(title: "Copy Answer") { [weak self] in
                ClipboardHistory.copy(text: calculation.answer)
                self?.close()
            },
            secondary: .init(title: "Use Answer") { [weak self] in
                self?.query = calculation.answer
            },
            tertiary: .init(title: "Paste Answer") { [weak self] in
                self?.close()
                if !ClipboardHistory.paste(text: calculation.answer) { NotchToast.copiedOnly() }
            }
        )
    }

    /// Things the Mac does, found by what's typed: "25" sets the volume to 25%.
    private func systemRows(_ text: String) -> [LauncherRow] {
        guard let setVolume else { return [] }
        var number = text.lowercased()
        for prefix in ["volume ", "vol "] where number.hasPrefix(prefix) { number.removeFirst(prefix.count) }
        if number.hasSuffix("%") { number.removeLast() }
        guard let percent = Int(number), (0...100).contains(percent) else { return [] }
        return [LauncherRow(
            id: "system:volume", title: "Set Volume to \(percent)%",
            icon: .symbol(percent == 0 ? "speaker.slash" : "speaker.wave.2"), accessory: "System Action",
            primary: .init(title: "Run System Action") { [weak self] in
                setVolume(percent)
                self?.close()
            }
        )]
    }

    /// What else to do with the text: always offered, after the results.
    private func fallbackRows(_ text: String) -> [LauncherRow] {
        let encoded = text.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? text
        return [
            LauncherRow(
                id: "use:files", title: "Search Files", icon: .symbol("doc.text.magnifyingglass"), accessory: "Command",
                primary: .init(title: "Search Files") { [weak self] in
                    guard let self else { return }
                    self.push(.files)
                    self.query = text
                }
            ),
            LauncherRow(
                id: "use:define", title: "Define Word", icon: .symbol("book.closed"), accessory: "Command",
                primary: .init(title: "Look Up") { [weak self] in
                    if let url = URL(string: "dict://" + encoded) { NSWorkspace.shared.open(url) }
                    self?.close()
                }
            ),
            LauncherRow(
                id: "use:web", title: "Search the Web", icon: .symbol("globe"), accessory: "Command",
                primary: .init(title: "Search the Web") { [weak self] in
                    if let url = URL(string: "https://www.google.com/search?q=" + encoded) { NSWorkspace.shared.open(url) }
                    self?.close()
                }
            ),
        ]
    }

    private func appRow(_ app: LaunchableApp) -> LauncherRow {
        LauncherRow(
            id: "app:" + app.id, title: app.name, icon: .image(apps.icon(for: app)), accessory: "Application",
            primary: .init(title: "Open Application") { [weak self] in
                self?.apps.open(app)
                self?.close()
            },
            secondary: .init(title: "Show in Finder") { [weak self] in
                NSWorkspace.shared.activateFileViewerSelecting([app.url])
                self?.close()
            },
            details: { FileDetails.of(app.url, isApp: true) }
        )
    }

    private func fileRow(_ file: FoundFile) -> LauncherRow {
        let folder = file.url.deletingLastPathComponent().path
            .replacingOccurrences(of: FileManager.default.homeDirectoryForCurrentUser.path, with: "~")
        return LauncherRow(
            id: "file:" + file.id, title: file.name, subtitle: folder, icon: .image(files.icon(for: file)),
            accessory: file.modified?.formatted(.relative(presentation: .named)),
            primary: .init(title: "Open") { [weak self] in
                self?.files.open(file)
                self?.close()
            },
            secondary: .init(title: "Show in Finder") { [weak self] in
                self?.files.reveal(file)
                self?.close()
            },
            tertiary: .init(title: "Copy file") { [weak self] in
                let pasteboard = NSPasteboard.general
                pasteboard.clearContents()
                pasteboard.writeObjects([file.url as NSURL])
                self?.say("Copied \(file.name)")
            },
            details: { FileDetails.of(file.url, isApp: false) },
            previewURL: file.url
        )
    }

    private func btdRow(_ result: BtdSearchResult) -> LauncherRow {
        let symbol: String
        let accessory: String
        switch result.kind {
        case .workItem: symbol = "checklist"; accessory = result.ref
        case .event: symbol = "calendar"; accessory = "Event"
        case .mail: symbol = "envelope"; accessory = "Mail"
        }
        let subtitle = [result.day.flatMap(Self.dayTitle), result.snippet == result.title ? nil : result.snippet]
            .compactMap { $0 }.joined(separator: " · ")
        return LauncherRow(
            id: "btd:" + result.id, title: result.title.isEmpty ? "(no subject)" : result.title,
            subtitle: subtitle.isEmpty ? nil : subtitle, icon: .symbol(symbol), accessory: accessory,
            primary: .init(title: "Open in btd") { [weak self] in self?.openBtd(result) }
        )
    }

    private func openBtd(_ result: BtdSearchResult) {
        switch result.kind {
        case .workItem:
            if let item = calendar.plane.items.first(where: { $0.identifier == result.ref }), let url = item.url {
                NSWorkspace.shared.open(url)
            } else if let url = calendar.webURL(hash: "work/" + result.ref) {
                NSWorkspace.shared.open(url)
            }
        case .event:
            let parts = result.ref.split(separator: "/", maxSplits: 1).map(String.init)
            let days = result.day.map { [CalendarDays.add($0, -1), $0, CalendarDays.add($0, 1)] } ?? []
            let known = days.flatMap { calendar.feed.events(onDay: $0) + calendar.grid.events(onDay: $0) }
            if let event = known.first(where: { $0.calendarId == parts.first && $0.id == parts.last }) {
                showEvent(event)
                return
            }
            if let url = calendar.webURL { NSWorkspace.shared.open(url) }
        case .mail:
            if let url = calendar.webURL(hash: "mail/" + result.ref) { NSWorkspace.shared.open(url) }
        }
        close()
    }

    // MARK: Clipboard

    var filteredClips: [ClipEntry] {
        let text = query.trimmingCharacters(in: .whitespaces)
        let entries = clipboard.entries.sorted { $0.pinned && !$1.pinned }
        return entries.filter { entry in
            guard clipFilter.includes(ClipLook(entry)) else { return false }
            guard !text.isEmpty else { return true }
            guard let body = entry.text else { return false }
            return body.localizedStandardContains(text) || (entry.source?.localizedStandardContains(text) ?? false)
        }
    }

    /// Pinned first, then by the day they were copied.
    private var clipboardSections: [LauncherSection] {
        var sections: [LauncherSection] = []
        for entry in filteredClips {
            let title = entry.pinned ? "Pinned" : (Self.dayTitle(DayKey.string(for: entry.copiedAt)) ?? "Earlier")
            if sections.last?.title == title {
                sections[sections.count - 1].rows.append(clipboardRow(entry))
            } else {
                sections.append(LauncherSection(title: title, rows: [clipboardRow(entry)]))
            }
        }
        return sections
    }

    /// The app a paste goes to, for "Paste to Notes".
    private var pasteTarget: String? {
        guard let app = NSWorkspace.shared.frontmostApplication, app.processIdentifier != getpid() else { return nil }
        return app.localizedName
    }

    private func clipboardRow(_ entry: ClipEntry) -> LauncherRow {
        let look = ClipLook(entry)
        let icon: LauncherIcon = switch look {
        case .text: .symbol(entry.pinned ? "pin.fill" : "doc.text")
        case .link: .symbol("link")
        case .color(let color, _): .color(color)
        case .image: clipboard.image(for: entry).map(LauncherIcon.image) ?? .symbol("photo")
        case .files(let urls):
            urls.first.map { .image(NSWorkspace.shared.icon(forFile: $0.path)) } ?? .symbol("doc")
        }
        return LauncherRow(
            id: "clip:" + entry.id.uuidString, title: entry.preview,
            subtitle: [entry.source, entry.copiedAt.formatted(.relative(presentation: .named))].compactMap { $0 }.joined(separator: " · "),
            icon: icon, accessory: entry.pinned ? "Pinned" : nil,
            primary: .init(title: pasteTarget.map { "Paste to \($0)" } ?? "Paste") { [weak self] in self?.paste(entry) },
            secondary: .init(title: "Copy") { [weak self] in
                self?.clipboard.copy(entry)
                self?.close()
            },
            tertiary: .init(title: entry.pinned ? "Unpin" : "Pin") { [weak self] in self?.clipboard.togglePin(entry) }
        )
    }

    private func paste(_ entry: ClipEntry) {
        close()
        if !clipboard.paste(entry) { NotchToast.copiedOnly() }
    }

    func deleteSelectedClip() {
        guard let entry = selectedClip else { return }
        clipboard.delete(entry)
        selection = min(selection, max(filteredClips.count - 1, 0))
    }

    // MARK: Emoji

    func pick(_ item: Emoji, keepOpen: Bool = false) {
        emoji.used(item)
        let glyph = item.glyph(tone: emoji.tone)
        if keepOpen {
            let pasteboard = NSPasteboard.general
            pasteboard.clearContents()
            pasteboard.setString(glyph, forType: .string)
            pasteboard.setData(Data(), forType: ClipboardHistory.marker)
            say("Copied \(glyph)")
            return
        }
        close()
        if !ClipboardHistory.paste(text: glyph) { NotchToast.copiedOnly() }
    }

    // MARK: Todos

    private func todoMatches(_ item: PlaneItem) -> Bool {
        let text = query.trimmingCharacters(in: .whitespaces)
        return text.isEmpty || item.title.localizedStandardContains(text) || item.identifier.localizedStandardContains(text)
    }

    private var todoSections: [LauncherSection] {
        guard calendar.readable.contains(.workItems) || !calendar.plane.items.isEmpty else {
            return [LauncherSection(title: nil, rows: [settingsRow("The btd token can't read work items", pane: .calendar)])]
        }
        let open = calendar.plane.items.filter { $0.isOpen && todoMatches($0) }
        let groups = PlaneAgenda.groups(open)
        var sections: [LauncherSection] = []
        let text = query.trimmingCharacters(in: .whitespaces)
        if !text.isEmpty, let project = defaultProject {
            sections.append(LauncherSection(title: nil, rows: [LauncherRow(
                id: "todo:new", title: "Add “\(text)”", subtitle: "To \(project.name), due today with ⌘↵",
                icon: .symbol("plus.circle"), accessory: project.identifier,
                primary: .init(title: "Add") { [weak self] in self?.addTodo(text, project: project, due: nil) },
                secondary: .init(title: "Add due today") { [weak self] in
                    self?.addTodo(text, project: project, due: DayKey.string(for: .now))
                }
            )]))
        }
        for group in PlaneAgenda.Group.allCases {
            guard let items = groups[group], !items.isEmpty else { continue }
            sections.append(LauncherSection(title: group.title, rows: items.map(todoRow)))
        }
        return sections
    }

    private var defaultProject: PlaneProject? {
        let projects = calendar.plane.projects.filter(\.enabled)
        if let id = prefs.launcherTodoProject, let chosen = projects.first(where: { $0.id == id }) { return chosen }
        return projects.first
    }

    private func todoRow(_ item: PlaneItem) -> LauncherRow {
        let project = calendar.plane.project(item.projectId)
        let subtitle = [item.due.flatMap(Self.dayTitle).map { "Due " + $0 }, project?.name, item.state?.name]
            .compactMap { $0 }.joined(separator: " · ")
        return LauncherRow(
            id: "todo:" + item.id, title: item.title, subtitle: subtitle.isEmpty ? nil : subtitle,
            icon: .check(done: !item.isOpen), accessory: item.identifier,
            primary: .init(title: item.isOpen ? "Mark done" : "Reopen") { [weak self] in
                guard let self else { return }
                Task {
                    let done = await self.calendar.plane.toggle(item)
                    if done == nil { self.say(self.calendar.plane.error ?? "btd didn't take the change. Marking done needs Work items › write.") }
                }
            },
            secondary: .init(title: "Open in btd") { [weak self] in
                if let url = item.url { NSWorkspace.shared.open(url) }
                self?.close()
            }
        )
    }

    private func addTodo(_ title: String, project: PlaneProject, due: String?) {
        Task {
            if await calendar.plane.create(projectId: project.id, title: title, due: due) != nil {
                query = ""
                say("Added to \(project.name)")
            } else {
                say(calendar.plane.error ?? "btd didn't add it. Adding needs Work items › write.")
            }
        }
    }

    // MARK: Calendar

    /// Today's events still to come and the next week's.
    private var upcomingEvents: [CalendarEvent] {
        let start = Calendar.current.startOfDay(for: .now)
        var seen = Set<String>()
        var events: [CalendarEvent] = []
        for offset in 0..<8 {
            guard let day = Calendar.current.date(byAdding: .day, value: offset, to: start) else { continue }
            for event in calendar.feed.events(on: day) where seen.insert(event.calendarId + event.id).inserted {
                if offset == 0, !event.allDay, (event.endDate ?? .distantFuture) < .now { continue }
                events.append(event)
            }
        }
        return events
    }

    private var eventSections: [LauncherSection] {
        let upcoming = upcomingEvents
        guard calendar.readable.contains(.events) || !upcoming.isEmpty else {
            return [LauncherSection(title: nil, rows: [settingsRow("The btd token can't read the calendar", pane: .calendar)])]
        }
        let text = query.trimmingCharacters(in: .whitespaces)
        let events = upcoming.filter {
            text.isEmpty || $0.title.localizedStandardContains(text) || ($0.location?.localizedStandardContains(text) ?? false)
        }
        let byDay = Dictionary(grouping: events) { DayKey.string(for: $0.startDate.map { max($0, Calendar.current.startOfDay(for: .now)) } ?? .now) }
        return byDay.keys.sorted().map { day in
            LauncherSection(title: Self.dayTitle(day), rows: byDay[day]!.map(eventRow))
        }
    }

    private func eventRow(_ event: CalendarEvent) -> LauncherRow {
        let meeting = event.meeting.flatMap(URL.init(string:))
        let color = NSColor(hex: calendar.feed.color(of: event))
        return LauncherRow(
            id: "event:" + event.calendarId + event.id, title: event.title.isEmpty ? "(no title)" : event.title,
            subtitle: event.location, icon: .symbol(meeting != nil ? "video.fill" : "circle.fill", tint: color),
            accessory: Self.when(event),
            primary: .init(title: "Show in calendar") { [weak self] in self?.showEvent(event) },
            secondary: meeting.map { url in .init(title: "Join meeting") { [weak self] in
                NSWorkspace.shared.open(url)
                self?.close()
            } } ?? event.link.flatMap(URL.init(string:)).map { url in .init(title: "Open in Google Calendar") { [weak self] in
                NSWorkspace.shared.open(url)
                self?.close()
            } }
        )
    }

    static func when(_ event: CalendarEvent) -> String {
        guard !event.allDay, let start = event.startDate else { return "All day" }
        let time = start.formatted(date: .omitted, time: .shortened)
        return Calendar.current.isDateInToday(start) ? time : start.formatted(.dateTime.weekday(.abbreviated)) + " " + time
    }

    static func dayTitle(_ key: String) -> String? {
        guard let date = DayKey.date(from: key) else { return nil }
        let calendar = Calendar.current
        if calendar.isDateInToday(date) { return "Today" }
        if calendar.isDateInTomorrow(date) { return "Tomorrow" }
        if calendar.isDateInYesterday(date) { return "Yesterday" }
        return date.formatted(.dateTime.weekday(.wide).month(.abbreviated).day())
    }

    // MARK: Mail

    private var mailSections: [LauncherSection] {
        switch mail.access {
        case .notAllowed:
            return [LauncherSection(title: nil, rows: [settingsRow("The btd token can't read mail", pane: .calendar)])]
        case .gmailNotConnected:
            return [LauncherSection(title: nil, rows: [LauncherRow(
                id: "mail:connect", title: "Gmail isn't connected to btd", subtitle: "Connect it in btd › Settings › Connections",
                icon: .symbol("envelope.badge"),
                primary: .init(title: "Open btd") { [weak self] in
                    if let url = self?.calendar.webURL(hash: "settings") { NSWorkspace.shared.open(url) }
                    self?.close()
                }
            )])]
        default:
            break
        }
        let text = query.trimmingCharacters(in: .whitespaces)
        let rows = mail.inbox.filter {
            text.isEmpty || $0.subject.localizedStandardContains(text) || $0.from.display.localizedStandardContains(text)
                || $0.snippet.localizedStandardContains(text)
        }
        let unread = rows.filter(\.unread), read = rows.filter { !$0.unread }
        var sections: [LauncherSection] = []
        if !unread.isEmpty { sections.append(LauncherSection(title: "Unread", rows: unread.map(mailRow))) }
        if !read.isEmpty { sections.append(LauncherSection(title: unread.isEmpty ? nil : "Inbox", rows: read.map(mailRow))) }
        return sections
    }

    private func mailRow(_ row: MailRow) -> LauncherRow {
        LauncherRow(
            id: "mail:" + row.id, title: row.subject.isEmpty ? "(no subject)" : row.subject,
            subtitle: row.from.display + (row.count > 1 ? " (\(row.count))" : "") + " · " + row.snippet,
            icon: .symbol(row.pinned ? "pin.fill" : row.starred ? "star.fill" : row.kind == "people" ? "person.crop.circle" : "newspaper",
                          tint: row.starred ? .systemYellow : nil),
            accessory: row.date.map(Self.mailTime),
            primary: .init(title: "Open in btd") { [weak self] in
                guard let self else { return }
                if let url = self.mail.webURL(for: row) { NSWorkspace.shared.open(url) }
                self.close()
            },
            secondary: .init(title: "Done (archive)") { [weak self] in
                guard let self else { return }
                Task {
                    await self.mail.done(row)
                    if let error = self.mail.error { self.say(error); self.mail.error = nil }
                }
            },
            tertiary: .init(title: row.unread ? "Mark read" : "Mark unread") { [weak self] in
                guard let self else { return }
                Task {
                    await self.mail.setRead(row, row.unread)
                    if let error = self.mail.error { self.say(error); self.mail.error = nil }
                }
            },
            isUnread: row.unread
        )
    }

    static func mailTime(_ date: Date) -> String {
        Calendar.current.isDateInToday(date)
            ? date.formatted(date: .omitted, time: .shortened)
            : date.formatted(.dateTime.month(.abbreviated).day())
    }

    @ObservationIgnored var openSettingsPane: (SettingsPane) -> Void = { _ in }

    private func settingsRow(_ title: String, pane: SettingsPane) -> LauncherRow {
        LauncherRow(
            id: "settings:" + title, title: title, subtitle: "Make a token with that permission in btd, then connect it in Settings › Calendar",
            icon: .symbol("exclamationmark.triangle"),
            primary: .init(title: "Open Settings") { [weak self] in
                self?.close()
                self?.openSettingsPane(pane)
            }
        )
    }

    // MARK: Actions

    /// One line of the ⌘K menu.
    struct ActionEntry: Identifiable {
        var shortcut: String
        var action: LauncherRow.Action
        var isDestructive = false
        var id: String { shortcut + action.title }
    }

    /// The selected row's actions, with their keys, for the ⌘K menu.
    var actionEntries: [ActionEntry] {
        if screen == .emoji {
            let results = emojiResults
            guard results.indices.contains(selection) else { return [] }
            let item = results[selection]
            return [
                ActionEntry(shortcut: "↵", action: .init(title: pasteTarget.map { "Paste to \($0)" } ?? "Paste Emoji") { [weak self] in
                    self?.pick(item)
                }),
                ActionEntry(shortcut: "⌘↵", action: .init(title: "Copy Emoji") { [weak self] in self?.pick(item, keepOpen: true) }),
            ]
        }
        guard let row = selectedRow else { return [] }
        var entries = [ActionEntry(shortcut: "↵", action: row.primary)]
        if let secondary = row.secondary { entries.append(ActionEntry(shortcut: "⌘↵", action: secondary)) }
        if let tertiary = row.tertiary { entries.append(ActionEntry(shortcut: "⌥↵", action: tertiary)) }
        if screen == .clipboard {
            entries.append(ActionEntry(shortcut: "⌘⌫", action: .init(title: "Delete") { [weak self] in self?.deleteSelectedClip() },
                                       isDestructive: true))
        }
        return entries
    }

    func runSelectedAction() {
        let entries = actionEntries
        guard entries.indices.contains(actionSelection) else { return }
        // Picked before closing the menu, which starts it over at the top.
        let action = entries[actionSelection].action
        showsActions = false
        action.run()
    }

    // MARK: Keys

    enum Move { case up, down, left, right }

    func move(_ direction: Move) {
        if screen == .emoji {
            let count = emojiResults.count
            guard count > 0 else { return }
            let step = switch direction {
            case .left: -1
            case .right: 1
            case .up: -Self.emojiColumns
            case .down: Self.emojiColumns
            }
            selection = min(max(selection + step, 0), count - 1)
            return
        }
        let count = rows.count
        guard count > 0 else { return }
        switch direction {
        case .up: selection = selection <= 0 ? count - 1 : selection - 1
        case .down: selection = selection >= count - 1 ? 0 : selection + 1
        case .left, .right: break
        }
    }

    /// Arrows, Return, and Backspace in an empty field, for the window that shows the
    /// launcher, before its search field sees them. True when handled. `arrowsAcross` lets
    /// Left and Right move too, for the centered launcher's tiles.
    func handleKey(_ event: NSEvent, in window: NSWindow, arrowsAcross: Bool = false) -> Bool {
        // Text being composed (Japanese, Chinese) keeps its own arrows and Return.
        if let editor = window.firstResponder as? NSTextView, editor.hasMarkedText() { return false }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let control = flags.contains(.control)
        let across = screen == .emoji || (arrowsAcross && query.isEmpty)
        switch Int(event.keyCode) {
        case 125: move(.down)
        case 126: move(.up)
        case 123 where across: screen == .emoji ? move(.left) : move(.up)
        case 124 where across: screen == .emoji ? move(.right) : move(.down)
        case 45 where control: move(.down) // ⌃N
        case 35 where control: move(.up) // ⌃P
        case 36, 76: activate(command: flags.contains(.command), option: flags.contains(.option))
        case 51 where flags.contains(.command) && screen == .clipboard: deleteSelectedClip()
        case 51 where query.isEmpty && screen != .root: back()
        default: return false
        }
        return true
    }

    /// Return with its modifiers: plain runs the row's main action, ⌘ the second, ⌥ the third.
    func activate(command: Bool, option: Bool) {
        if screen == .emoji {
            let results = emojiResults
            guard results.indices.contains(selection) else { return }
            pick(results[selection], keepOpen: command || option)
            return
        }
        guard let row = selectedRow else { return }
        if option, let tertiary = row.tertiary {
            tertiary.run()
        } else if command, let secondary = row.secondary {
            secondary.run()
        } else {
            row.primary.run()
        }
    }
}

extension NSColor {
    /// "#rrggbb", as btd sends calendar colors.
    convenience init?(hex: String) {
        var text = hex.trimmingCharacters(in: .whitespaces)
        if text.hasPrefix("#") { text.removeFirst() }
        guard text.count == 6, let value = UInt32(text, radix: 16) else { return nil }
        self.init(srgbRed: CGFloat((value >> 16) & 0xFF) / 255, green: CGFloat((value >> 8) & 0xFF) / 255,
                  blue: CGFloat(value & 0xFF) / 255, alpha: 1)
    }
}

/// Without Accessibility, a paste only copies; say so once with a sound.
enum NotchToast {
    static func copiedOnly() {
        NSSound.beep()
    }
}
