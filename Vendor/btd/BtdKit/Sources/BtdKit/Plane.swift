// Tasks live in the owner's self-hosted Plane. The btd server mirrors its work
// items and writes changes through (server/src/plane.ts); apps hold no Plane
// credentials. Mirrors shared/lib/plane.ts.
import Foundation
import Observation

/// Plane's state groups. Completed and cancelled items are closed; the rest are open.
public enum PlaneGroup: String, Codable, Sendable, CaseIterable {
    case backlog, unstarted, started, completed, cancelled, triage
    public init(from decoder: any Decoder) throws {
        // A group this build does not know is treated as open, never dropped.
        self = PlaneGroup(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .unstarted
    }
    public var isOpen: Bool { self != .completed && self != .cancelled }
}
public enum PlanePriority: String, Codable, Sendable, CaseIterable {
    case urgent, high, medium, low, none
    public init(from decoder: any Decoder) throws {
        self = PlanePriority(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .none
    }
    var rank: Int { switch self { case .urgent: 4; case .high: 3; case .medium: 2; case .low: 1; case .none: 0 } }
    /// The one, two or three bars btd draws; low and none draw nothing.
    public var bars: Int { switch self { case .urgent: 3; case .high: 2; case .medium: 1; default: 0 } }
    public var title: String { self == .none ? "No priority" : rawValue.capitalized }
}
/// The ring a work item draws: dashed, empty, half-filled or filled.
public enum BtdStage: String, Codable, CaseIterable, Sendable, Identifiable {
    case backlog, todo, doing, done
    public var id: Self { self }
    public init(_ group: PlaneGroup?) {
        switch group {
        case .backlog, .triage: self = .backlog
        case .started: self = .doing
        case .completed, .cancelled: self = .done
        default: self = .todo
        }
    }
}

public struct PlaneState: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var group: PlaneGroup
    /// #rrggbb, the state's colour in Plane.
    public var color: String
    public var isDefault: Bool?
    public var sequence: Double?
    public init(id: String, name: String, group: PlaneGroup, color: String = "#8a8f98", isDefault: Bool? = nil, sequence: Double? = nil) {
        self.id = id; self.name = name; self.group = group; self.color = color; self.isDefault = isDefault; self.sequence = sequence
    }
}
public struct PlaneProject: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    /// The prefix of its work item keys, for example `BTD`.
    public var identifier: String
    public var name: String
    public var enabled: Bool
    public var states: [PlaneState]
    public init(id: String, identifier: String, name: String, enabled: Bool = true, states: [PlaneState] = []) {
        self.id = id; self.identifier = identifier; self.name = name; self.enabled = enabled; self.states = states
    }
}
public struct PlaneItem: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var projectId: String
    /// The key shown in Plane, for example `BTD-12`.
    public var identifier: String
    public var title: String
    public var state: PlaneState?
    public var priority: PlanePriority
    /// Local days, YYYY-MM-DD.
    public var start: String?
    public var due: String?
    public var completedAt: Date?
    public var updatedAt: Date?
    public var assigneeIds: [String]?
    public var parentId: String?
    /// Opens the work item in Plane.
    public var link: String
    public init(id: String, projectId: String, identifier: String, title: String, state: PlaneState? = nil, priority: PlanePriority = .none,
                start: String? = nil, due: String? = nil, completedAt: Date? = nil, updatedAt: Date? = nil, parentId: String? = nil, link: String = "") {
        self.id = id; self.projectId = projectId; self.identifier = identifier; self.title = title; self.state = state; self.priority = priority
        self.start = start; self.due = due; self.completedAt = completedAt; self.updatedAt = updatedAt; self.parentId = parentId; self.link = link
    }
    public var isOpen: Bool { state?.group.isOpen ?? true }
    public var stage: BtdStage { BtdStage(state?.group) }
    /// Only http(s) links are ever opened.
    public var url: URL? { URL(string: link).flatMap { ["http", "https"].contains($0.scheme?.lowercased() ?? "") ? $0 : nil } }
    /// 3 overdue, 2 due today, 1 due within two days, 0 otherwise; closed items are never urgent.
    public func urgency(now: Date = .now, calendar: Calendar = .current) -> Int {
        guard isOpen, let due else { return 0 }
        let today = DayKey.string(for: now, calendar: calendar)
        if due < today { return 3 }
        if due == today { return 2 }
        let soon = calendar.date(byAdding: .day, value: 2, to: calendar.startOfDay(for: now)).map { DayKey.string(for: $0, calendar: calendar) } ?? today
        return due <= soon ? 1 : 0
    }
    /// The local day it was finished, for a completed item.
    public func finishedDay(calendar: Calendar = .current) -> String? {
        guard state?.group == .completed, let completedAt else { return nil }
        return DayKey.string(for: completedAt, calendar: calendar)
    }
}

/// What `GET plane/items` answers.
public struct PlaneFeed: Codable, Sendable {
    public struct User: Codable, Sendable, Hashable { public var id: String; public var name: String }
    public var connected: Bool
    public var syncedAt: Date?
    public var error: String?
    public var user: User?
    public var projects: [PlaneProject]
    public var items: [PlaneItem]
    public init(connected: Bool, syncedAt: Date? = nil, error: String? = nil, user: User? = nil, projects: [PlaneProject] = [], items: [PlaneItem] = []) {
        self.connected = connected; self.syncedAt = syncedAt; self.error = error; self.user = user; self.projects = projects; self.items = items
    }
}

public enum PlaneAgenda {
    public enum Group: String, CaseIterable, Sendable, Identifiable {
        case overdue, today, upcoming, undated
        public var id: Self { self }
        public var title: String { switch self { case .overdue: "Overdue"; case .today: "Today"; case .upcoming: "Upcoming"; case .undated: "No date" } }
    }
    /// Most pressing first: urgency, then Plane priority, then the due date, then the key read as a number.
    public static func order(_ a: PlaneItem, _ b: PlaneItem, now: Date = .now, calendar: Calendar = .current) -> Bool {
        let ua = a.urgency(now: now, calendar: calendar), ub = b.urgency(now: now, calendar: calendar)
        if ua != ub { return ua > ub }
        if a.priority.rank != b.priority.rank { return a.priority.rank > b.priority.rank }
        let da = a.due ?? "9999", db = b.due ?? "9999"
        if da != db { return da < db }
        return a.identifier.compare(b.identifier, options: .numeric) == .orderedAscending
    }
    /// Open items in the four agenda groups, each in priority order.
    public static func groups(_ items: [PlaneItem], now: Date = .now, calendar: Calendar = .current) -> [Group: [PlaneItem]] {
        let today = DayKey.string(for: now, calendar: calendar)
        var groups = Dictionary(uniqueKeysWithValues: Group.allCases.map { ($0, [PlaneItem]()) })
        for item in items where item.isOpen {
            let group: Group = item.due.map { $0 < today ? .overdue : $0 == today ? .today : .upcoming } ?? .undated
            groups[group, default: []].append(item)
        }
        return groups.mapValues { $0.sorted { order($0, $1, now: now, calendar: calendar) } }
    }
}

/// A change to a work item. A field left nil is not sent; `due` and `start` use `.some(nil)` to clear.
public struct PlaneItemPatch: Sendable {
    public var title: String?
    public var due: String??
    public var start: String??
    public var priority: PlanePriority?
    public var stateId: String?
    public var done: Bool?
    public init(title: String? = nil, due: String?? = nil, start: String?? = nil, priority: PlanePriority? = nil, stateId: String? = nil, done: Bool? = nil) {
        self.title = title; self.due = due; self.start = start; self.priority = priority; self.stateId = stateId; self.done = done
    }
    func body(id: String) -> [String: JSONValue] {
        var body: [String: JSONValue] = ["id": .string(id)]
        if let title { body["title"] = .string(title) }
        if let due { body["due"] = due.map(JSONValue.string) ?? .null }
        if let start { body["start"] = start.map(JSONValue.string) ?? .null }
        if let priority { body["priority"] = .string(priority.rawValue) }
        if let stateId { body["stateId"] = .string(stateId) }
        if let done { body["done"] = .bool(done) }
        return body
    }
}

@MainActor public protocol PlaneTransport: Sendable {
    func planeItems() async throws -> PlaneFeed
    func planeItems(from: String, to: String) async throws -> PlaneFeed
    func createPlaneItem(projectId: String, title: String, due: String?, priority: PlanePriority?) async throws -> PlaneItem
    func updatePlaneItem(id: String, _ patch: PlaneItemPatch) async throws -> PlaneItem
}

extension BtdAPIClient: PlaneTransport {
    private struct ItemReply: Decodable, Sendable { var item: PlaneItem }
    public func planeItems() async throws -> PlaneFeed { try await get("plane/items") }
    public func planeItems(from: String, to: String) async throws -> PlaneFeed {
        guard DayKey.valid(from), DayKey.valid(to) else { throw BtdError.invalidTask }
        return try await get("plane/items?from=\(from)&to=\(to)")
    }
    public func createPlaneItem(projectId: String, title: String, due: String? = nil, priority: PlanePriority? = nil) async throws -> PlaneItem {
        var body: [String: JSONValue] = ["projectId": .string(projectId), "title": .string(title)]
        if let due { body["due"] = .string(due) }
        if let priority { body["priority"] = .string(priority.rawValue) }
        let reply: ItemReply = try await post("plane/item/create", body: body)
        return reply.item
    }
    public func updatePlaneItem(id: String, _ patch: PlaneItemPatch) async throws -> PlaneItem {
        let reply: ItemReply = try await post("plane/item/update", body: patch.body(id: id))
        return reply.item
    }
}

/// The open work items and the ones around the calendar's visible range. The server is
/// the source; the last answer is kept on disk so the agenda opens offline. Writes need
/// the server: they go to Plane and the reply replaces the item here.
@Observable @MainActor public final class PlaneModel {
    public private(set) var items: [PlaneItem] = []
    public private(set) var projects: [PlaneProject] = []
    public private(set) var connected = false
    public private(set) var syncedAt: Date?
    /// Why the last refresh or write did not work, in words for the owner.
    public private(set) var error: String?
    public private(set) var loading = false
    /// True once anything was read, from disk or the server.
    public private(set) var loaded = false
    /// Items of the calendar's range, by id: due, starting or finished there.
    private var ranged: [String: PlaneItem] = [:]
    @ObservationIgnored private let transport: (any PlaneTransport)?
    @ObservationIgnored private let file: URL?
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var range: (from: String, to: String)?

    public init(transport: (any PlaneTransport)?, directory: URL?) {
        self.transport = transport; file = directory?.appendingPathComponent("plane.json")
    }
    /// Demo and preview data, without a server.
    public init(preview items: [PlaneItem], projects: [PlaneProject]) {
        transport = nil; file = nil
        self.items = items.filter(\.isOpen); self.projects = projects; connected = true; loaded = true
        ranged = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
    }

    public func project(_ id: String) -> PlaneProject? { projects.first { $0.id == id } }
    public func item(_ id: String) -> PlaneItem? { items.first { $0.id == id } ?? ranged[id] }
    public var agenda: [PlaneAgenda.Group: [PlaneItem]] { PlaneAgenda.groups(items) }
    /// Every item this model knows, open ones winning over the calendar's copy.
    private var known: [PlaneItem] { Array(ranged.merging(items.map { ($0.id, $0) }, uniquingKeysWith: { _, open in open }).values) }
    /// Open items due on a local day, most pressing first.
    public func due(onDay key: String) -> [PlaneItem] { items.filter { $0.due == key }.sorted { PlaneAgenda.order($0, $1) } }
    /// Items finished on a local day, newest first.
    public func finished(onDay key: String, calendar: Calendar = .current) -> [PlaneItem] {
        known.filter { $0.finishedDay(calendar: calendar) == key }.sorted { ($0.completedAt ?? .distantPast) > ($1.completedAt ?? .distantPast) }
    }
    public func overdueCount(now: Date = .now) -> Int { items.count { $0.urgency(now: now) == 3 } }

    private func show(_ feed: PlaneFeed) {
        items = feed.items.filter(\.isOpen); projects = feed.projects; connected = feed.connected; syncedAt = feed.syncedAt
        error = feed.connected ? feed.error : nil; loaded = true
    }
    private func accept(_ item: PlaneItem) {
        items.removeAll { $0.id == item.id }
        if item.isOpen { items.append(item) }
        ranged[item.id] = item
        save()
    }
    private func save() {
        guard let file else { return }
        let feed = PlaneFeed(connected: connected, syncedAt: syncedAt, error: nil, projects: projects, items: items)
        Task.detached(priority: .utility) {
            try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? BtdJSON.encoder().encode(feed).write(to: file, options: .atomic)
        }
    }

    /// Shows the last copy at once, then the server's answer. A failure keeps the copy and says so.
    public func refresh() async {
        guard let transport else { return }
        generation += 1; let current = generation
        if !loaded, let file, let data = try? Data(contentsOf: file), let cached = try? BtdJSON.decoder().decode(PlaneFeed.self, from: data) { show(cached) }
        loading = true
        defer { if current == generation { loading = false } }
        do {
            let feed = try await transport.planeItems()
            guard current == generation, !Task.isCancelled else { return }
            show(feed); save()
        } catch {
            guard current == generation, !Task.isCancelled else { return }
            self.error = error is CancellationError || (error as? URLError)?.code == .cancelled ? self.error
                : (error as? BtdError) == .unauthorized || (error as? BtdError) == .forbidden ? error.localizedDescription : "Offline: showing the last copy"
            loaded = true
        }
        if let range { await loadRange(from: range.from, to: range.to) }
    }

    /// The calendar's visible days: what was due, starts or was finished there.
    public func load(from: Date, to: Date, calendar: Calendar = .current) async {
        let a = DayKey.string(for: from, calendar: calendar), b = DayKey.string(for: to, calendar: calendar)
        range = (a, b)
        await loadRange(from: a, to: b)
    }
    private func loadRange(from: String, to: String) async {
        guard let transport, let feed = try? await transport.planeItems(from: from, to: to), range?.from == from, range?.to == to else { return }
        ranged = Dictionary(feed.items.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
    }

    /// Creates a work item. Returns nil and sets `error` when the server refuses.
    @discardableResult public func create(projectId: String, title: String, due: String? = nil, priority: PlanePriority? = nil) async -> PlaneItem? {
        let text = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let transport, !text.isEmpty, text.count <= 255, !text.contains(where: \.isNewline), due.map(DayKey.valid) ?? true else {
            error = BtdError.invalidTask.localizedDescription; return nil
        }
        do {
            let item = try await transport.createPlaneItem(projectId: projectId, title: text, due: due, priority: priority)
            error = nil; accept(item)
            return item
        } catch { self.error = Self.message(error); return nil }
    }
    @discardableResult public func update(_ item: PlaneItem, _ patch: PlaneItemPatch) async -> PlaneItem? {
        guard let transport else { return nil }
        do {
            let next = try await transport.updatePlaneItem(id: item.id, patch)
            error = nil; accept(next)
            return next
        } catch { self.error = Self.message(error); return nil }
    }
    /// The ring: an open item is marked done, a finished one reopened.
    @discardableResult public func toggle(_ item: PlaneItem) async -> PlaneItem? { await update(item, PlaneItemPatch(done: item.isOpen)) }

    static func message(_ error: any Error) -> String {
        switch error as? BtdError {
        case .unauthorized?, .forbidden?, .rejected?, .invalidTask?: error.localizedDescription
        case .server(404)?: "That work item or project no longer exists. Refresh and try again."
        case .server(409)?: "That project or work item is archived, or the change conflicts with it. Nothing was changed."
        case .server?: "The server did not accept the change. Nothing was changed."
        default: "The change needs a connection to the server. Nothing was changed."
        }
    }
}
