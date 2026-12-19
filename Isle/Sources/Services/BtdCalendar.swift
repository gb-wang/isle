import AppKit
import BtdKit
import Observation
import OSLog

/// btd's work items and calendar for the notch, read through btd's API with BtdKit's
/// own models: `PlaneModel` (work items, done and reopened with the ring) and
/// `CalendarModel` (Google Calendar events, the brief's weather, screen time). Both keep
/// their last answer on disk, so the notch shows it offline.
///
/// The calendar has its own token, since the recorder token can only upload screen
/// time. It needs Work items (read, and write for the ring), Calendar, Brief and Screen
/// time (read); without one of them that part is left out.
@Observable
final class BtdCalendar {
    typealias Part = CalendarPart

    private(set) var session: BtdSession?
    private(set) var accountName: String?
    /// What the token may read, as last checked.
    private(set) var readable: Set<Part> = []
    private(set) var plane: PlaneModel
    /// The list's days: the week before today to four weeks after.
    private(set) var feed: CalendarModel
    /// The full calendar's days, browsed apart from the list.
    private(set) var grid: CalendarModel
    private(set) var isBusy = false
    private(set) var refreshedAt: Date?
    var error: String?
    /// Which day and view the calendar shows; back to today each time the notch closes.
    let browser = CalendarBrowser()

    var isConnected: Bool { session != nil }

    @ObservationIgnored private var api: BtdAPIClient?
    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private var gridDays: (from: String, to: String)?
    @ObservationIgnored private var wakeObserver: NSObjectProtocol?
    @ObservationIgnored private let isPreview: Bool
    @ObservationIgnored private let defaults = UserDefaults.standard
    @ObservationIgnored private let log = Logger(subsystem: "com.gbwang.isle", category: "calendar")

    private static let sessionKey = "btd.calendar.session"
    private static let nameKey = "btd.calendar.accountName"
    private static let readableKey = "btd.calendar.readable"
    /// The web's settings page where tokens are made.
    static let tokenPage = "#settings"

    init() {
        isPreview = false
        let saved = defaults.data(forKey: Self.sessionKey).flatMap { try? JSONDecoder().decode(BtdSession.self, from: $0) }
        let token = saved.flatMap { IsleKeychain.token(for: $0, item: .calendar) }
        plane = PlaneModel(transport: nil, directory: nil)
        let empty = CalendarModel(api: nil, directory: nil)
        feed = empty
        grid = empty
        if let saved, let token {
            use(saved, client: BtdAPIClient(configuration: saved, token: token))
            accountName = defaults.string(forKey: Self.nameKey)
            readable = Set((defaults.stringArray(forKey: Self.readableKey) ?? []).compactMap(Part.init(rawValue:)))
        }
    }

    /// Synthetic data, without a server, for previews and UI tests.
    init(plane: PlaneModel, events: CalendarModel, accountName: String) {
        isPreview = true
        self.plane = plane
        feed = events
        grid = events
        session = try? BtdSession(server: URL(string: "https://btd.example")!, account: "synthetic")
        self.accountName = accountName
        readable = Set(Part.allCases)
    }

    /// The cache for one account, beside screen time's recordings.
    private static func directory(for session: BtdSession) -> URL {
        let id = Bundle.main.bundleIdentifier ?? "com.gbwang.isle"
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(id).appendingPathComponent("btd")
            .appendingPathComponent(session.key).appendingPathComponent("calendar")
    }

    private func use(_ session: BtdSession, client: BtdAPIClient) {
        self.session = session
        api = client
        let directory = Self.directory(for: session)
        plane = PlaneModel(transport: client, directory: directory)
        feed = CalendarModel(api: client, directory: directory)
        grid = feed.sibling()
        gridDays = nil
        refreshedAt = nil
    }

    // MARK: Refreshing

    /// Reads now and every five minutes, and again after the Mac wakes.
    func start() {
        guard !isPreview else {
            Task { await plane.refresh() }
            return
        }
        loop?.cancel()
        loop = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refresh(force: true)
                try? await Task.sleep(for: .seconds(300))
            }
        }
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { _ = Task { await self?.refresh(force: true) } }
        }
        if isConnected { Task { await checkAccess() } }
    }

    func stop() {
        loop?.cancel()
        loop = nil
    }

    /// Reads work items and the list's days. Within a minute of the last read it does
    /// nothing unless `force`d, so opening the notch often costs nothing.
    func refresh(force: Bool = false) async {
        guard api != nil else { return }
        if !force, let refreshedAt, Date.now.timeIntervalSince(refreshedAt) < 60 { return }
        refreshedAt = .now
        // Read the full calendar's opening days (this week and month) ahead, so opening
        // it shows them at once instead of loading while it grows.
        if gridDays == nil { gridDays = Self.span(of: CalendarDays.visible(.week, anchor: CalendarDays.today(), firstDay: CalendarDays.firstDay()), around: CalendarDays.today()) }
        let list = listDays()
        await setPlaneRange()
        async let items: Void = plane.refresh()
        async let days: Void = loadList(list, force: force)
        async let shown: Void = reloadGrid(force: force)
        _ = await (items, days, shown)
    }

    private func listDays(now: Date = .now) -> (from: Date, to: Date) {
        let today = Calendar.current.startOfDay(for: now)
        let from = Calendar.current.date(byAdding: .day, value: -7, to: today) ?? today
        let to = Calendar.current.date(byAdding: .day, value: 27, to: today) ?? today
        return (from, to)
    }

    private func loadList(_ days: (from: Date, to: Date), force: Bool) async {
        await feed.load(from: days.from, to: days.to, force: force)
    }

    private func reloadGrid(force: Bool) async {
        guard let gridDays, let from = CalendarDays.date(gridDays.from), let to = CalendarDays.date(gridDays.to) else { return }
        await grid.load(from: from, to: to, force: force)
    }

    /// The full calendar's days: what it shows and the month beside it.
    func show(days: [String]) async {
        guard let span = Self.span(of: days, around: browser.selected) else { return }
        guard gridDays?.from != span.from || gridDays?.to != span.to else { return }
        gridDays = span
        guard !isPreview else { return }
        // Open items are already current from the list; only the range's finished ones are new.
        async let shown: Void = reloadGrid(force: false)
        async let items: Void = setPlaneRange()
        _ = await (shown, items)
    }

    /// The days showing and the month around the selected day.
    private static func span(of days: [String], around selected: String) -> (from: String, to: String)? {
        guard let first = days.min(), let last = days.max() else { return nil }
        let month = CalendarDays.visible(.month, anchor: selected, firstDay: CalendarDays.firstDay())
        return (min(first, month.first ?? first), max(last, month.last ?? last))
    }

    /// Work items finished on the days showing: the list's, and the full calendar's when it shows.
    private func setPlaneRange() async {
        let list = listDays()
        var from = DayKey.string(for: list.from), to = DayKey.string(for: list.to)
        if let gridDays {
            from = min(from, gridDays.from)
            to = max(to, gridDays.to)
        }
        guard let start = CalendarDays.date(from), let end = CalendarDays.date(to) else { return }
        await plane.load(from: start, to: end)
    }

    /// The ring: an open work item is marked done, a finished one reopened.
    func toggle(_ item: PlaneItem) async {
        await plane.toggle(item)
    }

    // MARK: Connecting

    /// Connects with a token made in btd › Settings › Security & API.
    func connect(server: String, token: String) async {
        isBusy = true
        defer { isBusy = false }
        do {
            let url = try ServerAddress.normalize(server)
            let bearer = token.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !bearer.isEmpty else { throw BtdError.unauthorized }
            let identity = try await BtdAPIClient(configuration: try BtdSession(server: url, account: "verifying"), token: bearer).account()
            let session = try BtdSession(server: url, account: String(identity.id))
            let client = BtdAPIClient(configuration: session, token: bearer)
            let access = await Self.access(client)
            let parts = Set(access.filter { $0.value == true }.keys)
            guard parts.contains(.workItems) || parts.contains(.events) else {
                error = access.values.contains(nil)
                    ? "Couldn't reach btd to check the token. Try again."
                    : "That token can't read work items or the calendar. Make one with Work items and Calendar access."
                return
            }
            try IsleKeychain.save(bearer, for: session, item: .calendar)
            defaults.set(try JSONEncoder().encode(session), forKey: Self.sessionKey)
            defaults.set(identity.name, forKey: Self.nameKey)
            use(session, client: client)
            accountName = identity.name
            remember(parts)
            error = nil
            await refresh(force: true)
        } catch {
            self.error = error.localizedDescription
        }
    }

    func disconnect() {
        if let session { IsleKeychain.remove(for: session, item: .calendar) }
        defaults.removeObject(forKey: Self.sessionKey)
        defaults.removeObject(forKey: Self.nameKey)
        defaults.removeObject(forKey: Self.readableKey)
        session = nil
        api = nil
        accountName = nil
        readable = []
        plane = PlaneModel(transport: nil, directory: nil)
        feed = CalendarModel(api: nil, directory: nil)
        grid = feed
        gridDays = nil
        error = nil
    }

    /// Checks again what the token may read; a part that can't be checked keeps its last answer.
    func checkAccess() async {
        guard let api else { return }
        let access = await Self.access(api)
        var parts = readable
        for (part, allowed) in access {
            if allowed == true { parts.insert(part) } else if allowed == false { parts.remove(part) }
        }
        remember(parts)
    }

    private func remember(_ parts: Set<Part>) {
        readable = parts
        defaults.set(parts.map(\.rawValue).sorted(), forKey: Self.readableKey)
    }

    static func access(_ api: BtdAPIClient) async -> [Part: Bool?] {
        await CalendarAccess.check(api)
    }

    /// btd's web calendar, for "Open btd".
    var webURL: URL? { webURL(hash: "calendar") }

    /// A page of btd's web app, such as `mail/<thread>`.
    func webURL(hash: String) -> URL? {
        guard let server = session?.server, !isPreview else { return nil }
        return URL(string: server.absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/")) + "/#" + hash)
    }

    /// The same server and token, for btd's routes BtdKit doesn't cover (mail, search).
    var http: BtdHTTP? {
        guard let session, !isPreview, let token = IsleKeychain.token(for: session, item: .calendar) else { return nil }
        return BtdHTTP(server: session.server, token: token)
    }
}
