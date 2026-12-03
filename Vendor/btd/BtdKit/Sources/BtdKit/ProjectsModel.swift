import Foundation
import Observation

/// Every project and rule, as `GET /api/v1/btd/projects` returns it.
public struct ProjectsState: Codable, Sendable, Hashable {
    public var projects: [BtdProject]
    public var rules: [ProjectRule]
    public init(projects: [BtdProject] = [], rules: [ProjectRule] = []) {
        self.projects = projects; self.rules = rules
    }
}

/// Project and task totals for a range, with each day's totals (no pieces).
public struct ProjectRangeTotals: Codable, Sendable, Equatable {
    public struct Day: Codable, Sendable, Equatable {
        public var date: String
        public var projects: [ProjectTotal]
        public var tasks: [TaskTotal]
        public var unassigned: [CategoryTotal]
        public var leftOut: LeftOut
        public var total: Double
    }
    public var from: String
    public var to: String
    public var days: [Day]
    public var projects: [ProjectTotal]
    public var tasks: [TaskTotal]
    public var unassigned: [CategoryTotal]
    public var leftOut: LeftOut
    public var total: Double
    public init(from: String, to: String, days: [Day], projects: [ProjectTotal], tasks: [TaskTotal], unassigned: [CategoryTotal], leftOut: LeftOut, total: Double) {
        self.from = from; self.to = to; self.days = days; self.projects = projects; self.tasks = tasks
        self.unassigned = unassigned; self.leftOut = leftOut; self.total = total
    }
}

/// A rule proposed from repeated hand assignments; never applied by itself.
public struct RuleSuggestion: Codable, Sendable, Hashable, Identifiable {
    public var kind: ProjectRule.Kind
    public var pattern: String
    public var project: String
    public var periods: Int
    public var seconds: Double
    /// The earliest day of those assignments; an accepted rule starts there.
    public var from: String
    public var id: String { "\(kind.rawValue)|\(pattern.lowercased())|\(ProjectAttribution.key(project))" }
    public init(kind: ProjectRule.Kind, pattern: String, project: String, periods: Int, seconds: Double, from: String) {
        self.kind = kind; self.pattern = pattern; self.project = project; self.periods = periods; self.seconds = seconds; self.from = from
    }
}

@MainActor public protocol ProjectsTransport: Sendable {
    func projects() async throws -> ProjectsState
    func projectsWrite(_ route: String, body: [String: JSONValue]) async throws -> ProjectsState
    func projectPeriods(from: Double, to: Double) async throws -> [ManualPeriod]
    func createProjectPeriod(_ body: [String: JSONValue]) async throws -> ManualPeriod
    func deleteProjectPeriod(id: String) async throws
    func projectTotals(from: String, to: String, timeZone: String) async throws -> ProjectRangeTotals
    func projectSuggestions(today: String) async throws -> [RuleSuggestion]
    func dismissProjectSuggestion(_ body: [String: JSONValue]) async throws
}

extension BtdAPIClient: ProjectsTransport {
    public func projects() async throws -> ProjectsState { try await get("btd/projects") }
    public func projectsWrite(_ route: String, body: [String: JSONValue]) async throws -> ProjectsState { try await post("btd/projects/" + route, body: body) }
    public func projectPeriods(from: Double, to: Double) async throws -> [ManualPeriod] {
        struct Reply: Decodable, Sendable { var periods: [ManualPeriod] }
        let reply: Reply = try await get("btd/projects/periods?from=\(from)&to=\(to)")
        return reply.periods
    }
    public func createProjectPeriod(_ body: [String: JSONValue]) async throws -> ManualPeriod {
        struct Reply: Decodable, Sendable { var period: ManualPeriod }
        let reply: Reply = try await post("btd/projects/periods/create", body: body)
        return reply.period
    }
    public func deleteProjectPeriod(id: String) async throws {
        let _: [String: Bool] = try await post("btd/projects/periods/delete", body: ["id": .string(id)])
    }
    public func projectTotals(from: String, to: String, timeZone: String) async throws -> ProjectRangeTotals {
        let zone = timeZone.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(CharacterSet(charactersIn: "/_-+"))) ?? timeZone
        return try await get("btd/projects/totals?from=\(from)&to=\(to)&timeZone=\(zone)")
    }
    public func projectSuggestions(today: String) async throws -> [RuleSuggestion] {
        struct Reply: Decodable, Sendable { var suggestions: [RuleSuggestion] }
        let reply: Reply = try await get("btd/projects/suggestions?today=\(today)")
        return reply.suggestions
    }
    public func dismissProjectSuggestion(_ body: [String: JSONValue]) async throws {
        let _: [String: Bool] = try await post("btd/projects/suggestions/dismiss", body: body)
    }
}

/// Projects, rules and hand-assigned periods for one account (docs/PROJECTS.md).
///
/// The server owns them. This model caches the last answer for offline viewing and
/// changes nothing while offline. A synthetic model (the preview build) has no
/// server and applies changes in memory only. Attribution is computed here with
/// the same engine as the server, from the day's spans, the timer's sessions and
/// the timer sessions the app already has.
@Observable @MainActor public final class ProjectsModel {
    public private(set) var state: ProjectsState
    /// Every hand-assigned period loaded so far, by id.
    public private(set) var periods: [String: ManualPeriod] = [:]
    public private(set) var online = false
    public private(set) var busy = false
    /// Rules proposed from repeated hand assignments.
    public private(set) var suggestions: [RuleSuggestion] = []
    /// This calendar week's totals, for tag chips and analytics; nil until loaded.
    public private(set) var week: ProjectRangeTotals?
    /// The last 30 days' totals, for analytics.
    public private(set) var month: ProjectRangeTotals?
    public var error: String?
    public let synthetic: Bool
    @ObservationIgnored private let transport: ProjectsTransport?
    @ObservationIgnored private let file: URL?

    private struct Cache: Codable { var state: ProjectsState; var periods: [ManualPeriod] }

    public init(directory: URL?, transport: ProjectsTransport?) {
        self.transport = transport; synthetic = false
        file = directory?.appendingPathComponent("projects.json")
        let cache = file.flatMap { try? Data(contentsOf: $0) }.flatMap { try? JSONDecoder().decode(Cache.self, from: $0) }
        state = cache?.state ?? ProjectsState()
        periods = Dictionary((cache?.periods ?? []).map { ($0.id, $0) }, uniquingKeysWith: { _, b in b })
    }
    /// Synthetic data only; nothing is sent or saved.
    public init(synthetic state: ProjectsState, week: ProjectRangeTotals? = nil, suggestions: [RuleSuggestion] = []) {
        self.state = state; transport = nil; file = nil; synthetic = true; online = true
        self.week = week; month = week; self.suggestions = suggestions
    }

    public var canEdit: Bool { synthetic || (online && transport != nil) }
    public var active: [BtdProject] { state.projects.filter { $0.archivedOn == nil } }

    public func project(_ tag: String?) -> BtdProject? {
        guard let tag else { return nil }
        let key = ProjectAttribution.key(tag)
        return state.projects.first { ProjectAttribution.key($0.tag) == key }
    }
    public func rules(for tag: String) -> [ProjectRule] {
        let key = ProjectAttribution.key(tag)
        return state.rules.filter { ProjectAttribution.key($0.project) == key }
    }
    /// The btd project that stands for a Plane project, which is where its work items' time goes.
    public func project(planeId: String?) -> BtdProject? {
        guard let planeId else { return nil }
        return state.projects.first { $0.planeId == planeId }
    }

    // MARK: loading

    public func refresh() async {
        guard let transport else { return }
        do {
            state = try await transport.projects()
            online = true; error = nil
            save()
        } catch { online = false; self.error = "Offline · showing saved projects" }
    }

    /// Loads the periods that overlap a range of Unix seconds.
    public func loadPeriods(from: Double, to: Double) async {
        guard let transport else { return }
        do {
            let loaded = try await transport.projectPeriods(from: from, to: to)
            periods = periods.filter { !($0.value.start < to && $0.value.end > from) }
            for period in loaded { periods[period.id] = period }
            online = true
            save()
        } catch { online = false }
    }

    // MARK: attribution

    /// Where each moment of a day went: the same answer the server gives for the same inputs.
    public func attribute(day: ScreenDay, sessions: [ProjectTimerSession], now: Date = .now, calendar: Calendar = .current) -> DayAttribution {
        var calendar = calendar
        if let name = day.timeZone, let zone = TimeZone(identifier: name) { calendar.timeZone = zone }
        let start = day.dayStart ?? DayKey.date(from: day.date, calendar: calendar).map { calendar.startOfDay(for: $0).timeIntervalSince1970 } ?? 0
        let end = day.dayEnd ?? start + 86400
        let timers = sessions.compactMap { session -> TimerWork? in
            let segments = session.segments.map { TimerWork.Segment(start: $0.start.timeIntervalSince1970, end: ($0.end ?? now).timeIntervalSince1970) }
                .filter { $0.end > $0.start && $0.start < end && $0.end > start }
            guard !segments.isEmpty else { return nil }
            return TimerWork(sessionId: session.id, taskId: session.itemId, project: project(session.project)?.tag ?? session.project, segments: segments)
        }
        let periods = periods.values.filter { $0.start < end && $0.end > start }.sorted { ($0.start, $0.id) < ($1.start, $1.id) }
        return ProjectAttribution.attribute(AttributionInput(date: day.date, dayStart: start, dayEnd: end, spans: day.attributableSpans, projects: state.projects,
                                                             rules: state.rules, periods: periods, timers: timers))
    }

    /// Loads this week (from the calendar's first weekday) and the last 30 days.
    public func loadTotals(now: Date = .now, calendar: Calendar = .current) async {
        guard transport != nil else { return }
        let today = calendar.startOfDay(for: now)
        let weekStart = calendar.dateInterval(of: .weekOfYear, for: today)?.start ?? today
        let monthStart = calendar.date(byAdding: .day, value: -29, to: today) ?? today
        let zone = calendar.timeZone.identifier
        if let value = await totals(from: DayKey.string(for: weekStart, calendar: calendar), to: DayKey.string(for: today, calendar: calendar), timeZone: zone) { week = value }
        if let value = await totals(from: DayKey.string(for: monthStart, calendar: calendar), to: DayKey.string(for: today, calendar: calendar), timeZone: zone) { month = value }
    }
    /// This week's seconds for a project tag, or nil when it is not a project or not loaded.
    public func weekSeconds(_ tag: String) -> Double? {
        guard let week, let project = project(tag) else { return nil }
        return week.projects.first { ProjectAttribution.key($0.project) == ProjectAttribution.key(project.tag) }?.seconds ?? 0
    }

    public func loadSuggestions(today: String = DayKey.string(for: .now)) async {
        guard let transport else { return }
        do { suggestions = try await transport.projectSuggestions(today: today); online = true } catch { online = false }
    }
    /// Creates the suggested rule from the day of the earliest assignment it came from.
    @discardableResult public func accept(_ suggestion: RuleSuggestion) async -> Bool {
        guard await addRule(kind: suggestion.kind, pattern: suggestion.pattern, project: suggestion.project, from: suggestion.from) else { return false }
        suggestions.removeAll { $0.id == suggestion.id }
        return true
    }
    /// "Not now": the server stops proposing it.
    @discardableResult public func dismiss(_ suggestion: RuleSuggestion) async -> Bool {
        if synthetic { suggestions.removeAll { $0.id == suggestion.id }; return true }
        guard canEdit, let transport else { error = "Changing suggestions needs a connection to your server."; return false }
        do {
            try await transport.dismissProjectSuggestion(["kind": .string(suggestion.kind.rawValue), "pattern": .string(suggestion.pattern), "project": .string(suggestion.project)])
            suggestions.removeAll { $0.id == suggestion.id }
            return true
        } catch { self.error = "Could not dismiss: " + error.localizedDescription; return false }
    }

    public func totals(from: String, to: String, timeZone: String) async -> ProjectRangeTotals? {
        guard let transport else { return nil }
        do { return try await transport.projectTotals(from: from, to: to, timeZone: timeZone) } catch { online = false; return nil }
    }

    /// The most specific matcher a span offers, as "Always" and rule suggestions propose it.
    /// Mirrors `proposedRule` in shared/lib/projects.ts.
    public static func proposedRule(for span: ScreenSpan) -> (ProjectRule.Kind, String) {
        if let path = span.path, !path.isEmpty {
            if path.range(of: "^/Users/[^/]+/(Downloads|Desktop|Documents)/[^/]+$", options: .regularExpression) != nil {
                if let stem = titleStem((path as NSString).lastPathComponent) { return (.title, stem) }
            } else if let slash = path.lastIndex(of: "/") {
                return (.path, String(path[...slash]))
            }
        }
        if let repo = span.repo, !repo.isEmpty { return (.repo, ProjectAttribution.normalizeLocation(repo)) }
        if let page = span.page, !page.isEmpty {
            let parts = ProjectAttribution.normalizeLocation(page).split(separator: "/")
            if parts.count >= 2 { return (.site, parts[0] + "/" + parts[1] + "/") }
        }
        if let domain = span.domain, !domain.isEmpty { return (.site, ProjectAttribution.normalizeLocation(domain)) }
        return (.app, span.bundleId)
    }
    /// "Problem Set 7.pdf" is "Problem Set": no extension or trailing numbering.
    public static func titleStem(_ name: String) -> String? {
        let stem = name.replacingOccurrences(of: "\\.[A-Za-z0-9]{1,5}$", with: "", options: .regularExpression)
            .replacingOccurrences(of: "[\\s_\\-.#()\\[\\]]*\\d+[\\s_\\-.)\\]]*$", with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
        return stem.count >= 4 ? stem : nil
    }

    // MARK: projects

    @discardableResult public func promote(_ tag: String, color: String? = nil) async -> Bool {
        var body: [String: JSONValue] = ["tag": .string(tag)]
        if let color { body["color"] = .string(color) }
        return await write("promote", body) { state in
            guard self.project(tag) == nil else { return }
            let palette = ["#4F6BED", "#E0803A", "#2E9E6B", "#B4529E", "#C9A227", "#3A9BB8", "#D0564B", "#7A6FD0"]
            var name = tag.trimmingCharacters(in: .whitespacesAndNewlines)
            if name.hasPrefix("#") { name.removeFirst() }
            state.projects.append(BtdProject(tag: name, color: color ?? palette[state.projects.count % palette.count]))
            state.projects.sort { ProjectAttribution.key($0.tag) < ProjectAttribution.key($1.tag) }
        }
    }
    /// Ties a project (with its rules and history) to a Plane project, or unties it with nil.
    @discardableResult public func link(_ tag: String, planeId: String?) async -> Bool {
        await write("link", ["tag": .string(tag), "planeId": planeId.map(JSONValue.string) ?? .null]) { state in
            let key = ProjectAttribution.key(tag)
            for index in state.projects.indices {
                if ProjectAttribution.key(state.projects[index].tag) == key { state.projects[index].planeId = planeId }
                else if planeId != nil, state.projects[index].planeId == planeId { state.projects[index].planeId = nil }
            }
        }
    }
    @discardableResult public func setColor(_ tag: String, color: String) async -> Bool {
        await write("update", ["tag": .string(tag), "color": .string(color)]) { state in
            if let index = state.projects.firstIndex(where: { ProjectAttribution.key($0.tag) == ProjectAttribution.key(tag) }) { state.projects[index].color = color }
        }
    }
    /// Ends every rule on `date`; past days keep their attribution.
    @discardableResult public func archive(_ tag: String, on date: String) async -> Bool {
        await write("update", ["tag": .string(tag), "archived": .bool(true), "date": .string(date)]) { state in
            let key = ProjectAttribution.key(tag)
            guard let index = state.projects.firstIndex(where: { ProjectAttribution.key($0.tag) == key }), state.projects[index].archivedOn == nil else { return }
            state.projects[index].archivedOn = date
            state.rules = state.rules.compactMap { rule in
                guard ProjectAttribution.key(rule.project) == key else { return rule }
                if rule.from > date { return nil }
                var rule = rule
                if rule.to.map({ $0 > date }) ?? true { rule.to = date }
                return rule
            }
        }
    }
    @discardableResult public func unarchive(_ tag: String) async -> Bool {
        await write("update", ["tag": .string(tag), "archived": .bool(false)]) { state in
            if let index = state.projects.firstIndex(where: { ProjectAttribution.key($0.tag) == ProjectAttribution.key(tag) }) { state.projects[index].archivedOn = nil }
        }
    }
    /// Renames the project's tag on its rules, periods and timer sessions.
    @discardableResult public func rename(_ tag: String, to newTag: String) async -> Bool {
        var name = newTag.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.hasPrefix("#") { name.removeFirst() }
        guard !name.isEmpty, !name.contains(where: \.isWhitespace) else { error = "A tag is one word, without spaces."; return false }
        return await write("rename", ["tag": .string(tag), "to": .string(name)]) { state in
            let from = ProjectAttribution.key(tag)
            for index in state.projects.indices where ProjectAttribution.key(state.projects[index].tag) == from { state.projects[index].tag = name }
            for index in state.rules.indices where ProjectAttribution.key(state.rules[index].project) == from { state.rules[index].project = name }
        }
    }
    /// Removes the project and its rules; recorded time stays, unassigned.
    @discardableResult public func demote(_ tag: String) async -> Bool {
        await write("demote", ["tag": .string(tag)]) { state in
            let key = ProjectAttribution.key(tag)
            state.projects.removeAll { ProjectAttribution.key($0.tag) == key }
            state.rules.removeAll { ProjectAttribution.key($0.project) == key }
        }
    }
    @discardableResult public func addRule(kind: ProjectRule.Kind, pattern: String, project: String, from: String, to: String? = nil, countsWhileIdle: Bool = false) async -> Bool {
        let id = UUID().uuidString.lowercased()
        let trimmed = pattern.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { error = "A rule needs something to match."; return false }
        return await write("rules/create", ["id": .string(id), "kind": .string(kind.rawValue), "pattern": .string(trimmed), "project": .string(project),
                                            "from": .string(from), "to": to.map(JSONValue.string) ?? .null, "countsWhileIdle": .bool(countsWhileIdle)]) { state in
            state.rules.append(ProjectRule(id: id, kind: kind, pattern: trimmed, project: self.project(project)?.tag ?? project, from: from, to: to,
                                           countsWhileIdle: countsWhileIdle, createdAt: ISO8601DateFormatter.btd.string(from: .now)))
        }
    }
    /// Saves every editable field of a rule.
    @discardableResult public func update(rule: ProjectRule) async -> Bool {
        await write("rules/update", ["id": .string(rule.id), "kind": .string(rule.kind.rawValue), "pattern": .string(rule.pattern), "project": .string(rule.project),
                                     "from": .string(rule.from), "to": rule.to.map(JSONValue.string) ?? .null, "countsWhileIdle": .bool(rule.countsWhileIdle)]) { state in
            if let index = state.rules.firstIndex(where: { $0.id == rule.id }) { state.rules[index] = rule }
        }
    }
    /// Off ends the rule yesterday, so today and later are no longer matched; on reopens it.
    @discardableResult public func setEnabled(_ rule: ProjectRule, _ enabled: Bool, today: String) async -> Bool {
        var next = rule
        next.to = enabled ? nil : Self.day(before: today)
        return await update(rule: next)
    }
    public static func enabled(_ rule: ProjectRule, today: String) -> Bool { rule.to.map { $0 >= today } ?? true }
    @discardableResult public func deleteRule(_ id: String) async -> Bool {
        await write("rules/delete", ["id": .string(id)]) { state in state.rules.removeAll { $0.id == id } }
    }
    /// Copies another project's matchers (last term's course) from a start day.
    @discardableResult public func copyRules(from source: String, to target: String, start: String) async -> Bool {
        await write("rules/copy", ["from": .string(source), "to": .string(target), "start": .string(start)]) { state in
            let have = Set(self.rules(for: target).filter { ($0.to ?? start) >= start }.map { "\($0.kind.rawValue)\u{0}\($0.pattern.lowercased())" })
            var seen = have
            for rule in self.rules(for: source) where seen.insert("\(rule.kind.rawValue)\u{0}\(rule.pattern.lowercased())").inserted {
                state.rules.append(ProjectRule(id: UUID().uuidString.lowercased(), kind: rule.kind, pattern: rule.pattern, project: self.project(target)?.tag ?? target,
                                               from: start, countsWhileIdle: rule.countsWhileIdle, createdAt: ISO8601DateFormatter.btd.string(from: .now)))
            }
        }
    }

    // MARK: periods

    /// Assigns a range by hand to a project, or to none to clear automatic attribution.
    @discardableResult public func assign(start: Double, end: Double, project: String?) async -> Bool {
        guard end > start else { return false }
        let id = UUID().uuidString.lowercased()
        let createdAt = ISO8601DateFormatter.btd.string(from: .now)
        if synthetic {
            periods[id] = ManualPeriod(id: id, start: start, end: end, project: project.flatMap { self.project($0)?.tag }, createdAt: createdAt)
            return true
        }
        guard canEdit, let transport else { error = "Assigning time needs a connection to your server."; return false }
        busy = true; defer { busy = false }
        do {
            let period = try await transport.createProjectPeriod(["id": .string(id), "start": .number(start), "end": .number(end), "project": project.map(JSONValue.string) ?? .null])
            periods[period.id] = period; error = nil
            save()
            return true
        } catch { self.error = "Could not assign that time: " + error.localizedDescription; return false }
    }
    @discardableResult public func deletePeriod(_ id: String) async -> Bool {
        if synthetic { periods[id] = nil; return true }
        guard canEdit, let transport else { error = "Changing assignments needs a connection to your server."; return false }
        busy = true; defer { busy = false }
        do {
            try await transport.deleteProjectPeriod(id: id)
            periods[id] = nil; error = nil
            save()
            return true
        } catch { self.error = "Could not remove that assignment: " + error.localizedDescription; return false }
    }

    // MARK: plumbing

    /// Sends a write and adopts the server's state; a synthetic model applies `local` instead.
    private func write(_ route: String, _ body: [String: JSONValue], local: @escaping (inout ProjectsState) -> Void) async -> Bool {
        // A copy, because the edit may read `state` (for example to find a project) while it runs.
        if synthetic { var next = state; local(&next); state = next; return true }
        guard canEdit, let transport else { error = "Changing projects needs a connection to your server."; return false }
        guard !busy else { error = "Wait for the current change."; return false }
        busy = true; defer { busy = false }
        do {
            state = try await transport.projectsWrite(route, body: body)
            error = nil
            save()
            return true
        } catch BtdError.server(let status) where status == 404 || status == 409 || status == 400 {
            await refresh()
            error = status == 409 ? "That conflicts with the saved projects (an archived project, or a reused id)." : "The server refused that change."
            return false
        } catch { self.error = "Could not save: " + error.localizedDescription; return false }
    }

    private func save() {
        guard let file else { return }
        let cache = Cache(state: state, periods: periods.values.sorted { ($0.start, $0.id) < ($1.start, $1.id) })
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(cache).write(to: file, options: .atomic)
        } catch {}
    }

    public static func day(before key: String) -> String {
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = TimeZone(identifier: "UTC")!
        guard let date = DayKey.date(from: key, calendar: calendar), let previous = calendar.date(byAdding: .day, value: -1, to: date) else { return key }
        return DayKey.string(for: previous, calendar: calendar)
    }
}

extension ISO8601DateFormatter {
    /// Millisecond UTC timestamps, as the server writes them.
    static var btd: ISO8601DateFormatter {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }
}
