import Foundation

/// A day's attribution with the grouping and wording every surface shares
/// (Mac Screen time, and later iOS and the web). Keys are a project tag,
/// `unassigned.<category>`, or the filter `unassigned`.
public struct ProjectDayLens: Sendable {
    public struct Run: Identifiable, Sendable {
        public let key: String
        public var start: Double
        public var end: Double
        public var pieces: [AttributedPiece]
        public var id: String { "\(key)-\(Int(start))" }
        /// Counted seconds; idle time nothing kept is in no total.
        public var seconds: Double { pieces.filter(\.counted).map(\.seconds).reduce(0, +) }
    }

    /// The spans `AttributedPiece.span` indexes: activity, then idle stretches.
    public let spans: [ScreenSpan]
    public let attribution: DayAttribution
    public let state: ProjectsState
    private let titles: [String: String]

    public init(day: ScreenDay, attribution: DayAttribution, state: ProjectsState, sessions: [ProjectTimerSession]) {
        spans = day.attributableSpans; self.attribution = attribution; self.state = state
        var titles: [String: String] = [:]
        // A piece carries a work item id only when its session named one; the session id finds a note.
        for session in sessions where !session.title.isEmpty {
            titles[session.id] = session.title
            if let item = session.itemId { titles[item] = session.title }
        }
        self.titles = titles
    }

    public var pieces: [AttributedPiece] { attribution.pieces }
    public func span(_ piece: AttributedPiece) -> ScreenSpan? { piece.span.flatMap { spans.indices.contains($0) ? spans[$0] : nil } }
    public func project(_ tag: String?) -> BtdProject? {
        guard let tag else { return nil }
        let key = ProjectAttribution.key(tag)
        return state.projects.first { ProjectAttribution.key($0.tag) == key }
    }

    // MARK: keys

    public func key(_ piece: AttributedPiece) -> String { piece.project ?? "unassigned." + (piece.category ?? "other") }
    public static func isUnassigned(_ key: String) -> Bool { key.hasPrefix("unassigned") }
    /// The category behind an `unassigned.<category>` key.
    public static func category(of key: String) -> String? { key.hasPrefix("unassigned.") ? String(key.dropFirst(11)) : nil }
    public func matches(_ focus: String?, _ piece: AttributedPiece) -> Bool {
        guard let focus else { return true }
        return key(piece) == focus || (focus == "unassigned" && piece.project == nil)
    }
    public static func keyMatches(_ focus: String?, _ key: String) -> Bool {
        guard let focus else { return true }
        return key == focus || (focus == "unassigned" && isUnassigned(key))
    }
    /// Counted seconds by key, projects first, then unassigned categories; largest first.
    public var totals: [(key: String, seconds: Double)] {
        var sums: [String: Double] = [:]
        for piece in pieces where piece.counted { sums[key(piece), default: 0] += piece.seconds }
        return sums.map { (key: $0.key, seconds: $0.value) }.sorted {
            Self.isUnassigned($0.key) == Self.isUnassigned($1.key) ? ($0.seconds != $1.seconds ? $0.seconds > $1.seconds : $0.key < $1.key) : !Self.isUnassigned($0.key)
        }
    }
    public var countedSeconds: Double { pieces.filter(\.counted).map(\.seconds).reduce(0, +) }
    public var unassignedSeconds: Double { pieces.filter { $0.counted && $0.project == nil }.map(\.seconds).reduce(0, +) }

    // MARK: wording

    public func taskTitle(_ id: String?) -> String? { id.flatMap { titles[$0] } }
    /// Why a moment went where it did, for hover text and Activity details.
    public func reason(_ piece: AttributedPiece) -> String {
        let idle = span(piece)?.idle == true ? " · idle, kept" : ""
        switch piece.source {
        case .manual: return "Assigned by hand"
        case .timer: return "Timer" + ((taskTitle(piece.taskId) ?? taskTitle(piece.sessionId)).map { " · " + $0 } ?? "") + idle
        case .rule:
            guard let rule = state.rules.first(where: { $0.id == piece.ruleId }) else { return "Rule" }
            return "\(rule.kind.label) \(rule.pattern) → #\(rule.project)" + idle
        case .none:
            if piece.flag == .leisure { return "Leisure during the \(taskTitle(piece.taskId) ?? taskTitle(piece.sessionId) ?? "project") timer · left out" }
            if piece.flag == .idle { return "Idle with no timer or idle-friendly rule · not counted" }
            if piece.periodId != nil { return "Cleared by hand" }
            if piece.sessionId != nil { return "Timer · \(taskTitle(piece.taskId) ?? taskTitle(piece.sessionId) ?? "a session") · no project" }
            return "No rule matched"
        }
    }
    public func appName(_ piece: AttributedPiece) -> String {
        if let span = span(piece) { return span.appName }
        return piece.source == .timer ? "Timer" : piece.source == .manual ? "Assigned by hand" : "Not recorded"
    }
    public func windowTitle(_ piece: AttributedPiece) -> String? {
        guard let span = span(piece) else { return taskTitle(piece.taskId) ?? taskTitle(piece.sessionId) }
        return span.title ?? span.domain
    }
    /// The most specific location a span offers, for a detail line.
    public func detail(_ piece: AttributedPiece) -> String? {
        guard let span = span(piece) else { return nil }
        return span.path ?? span.page ?? span.repo ?? span.domain
    }

    // MARK: grouping

    /// Contiguous runs of pieces that share a key; gaps up to a minute join.
    public static func runs(_ pieces: [AttributedPiece], key: (AttributedPiece) -> String) -> [Run] {
        var result: [Run] = []
        for piece in pieces.sorted(by: { $0.start < $1.start }) {
            let value = key(piece)
            if var last = result.last, last.key == value, piece.start - last.end <= 60 {
                last.end = max(last.end, piece.end); last.pieces.append(piece)
                result[result.count - 1] = last
            } else {
                result.append(Run(key: value, start: piece.start, end: piece.end, pieces: [piece]))
            }
        }
        return result
    }
    /// The ranges a set of pieces covers, for assigning them as periods.
    public static func ranges(_ pieces: [AttributedPiece]) -> [ProjectRange] {
        runs(pieces) { _ in "" }.map { ProjectRange(start: $0.start, end: $0.end) }
    }
    /// The project lane: what the time was for.
    public func projectRuns() -> [Run] {
        Self.runs(pieces.filter(\.counted)) { "\($0.project ?? "")|\($0.taskId ?? "")|\($0.source.rawValue)|\($0.flag?.rawValue ?? "")" }
    }
    /// The activity lane: what was recorded, one run per span.
    public func activityRuns() -> [Run] {
        Self.runs(pieces.filter { $0.span != nil }) { "\($0.span ?? -1)|\($0.counted)" }
    }
    /// Pieces grouped by app, window or site, largest first.
    public func grouped(_ pieces: [AttributedPiece], by list: ProjectList) -> [(label: String, seconds: Double, pieces: [AttributedPiece])] {
        let key: (AttributedPiece) -> String? = switch list {
        case .windows: { windowTitle($0) ?? span($0)?.appName }
        case .sites: { span($0)?.domain }
        case .apps, .projects: { span($0)?.appName }
        }
        return Dictionary(grouping: pieces.filter { key($0) != nil }) { key($0)! }
            .map { (label: $0.key, seconds: $0.value.map(\.seconds).reduce(0, +), pieces: $0.value) }
            .sorted { $0.seconds != $1.seconds ? $0.seconds > $1.seconds : $0.label < $1.label }
    }
    /// "#calc 1h · Unassigned 5m", largest first.
    public static func split(_ pieces: [AttributedPiece], duration: (Double) -> String) -> String {
        var sums: [String: Double] = [:]
        for piece in pieces { sums[piece.project.map { "#" + $0 } ?? "Unassigned", default: 0] += piece.seconds }
        return sums.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }.map { "\($0.key) \(duration($0.value))" }.joined(separator: " · ")
    }
}

public enum ProjectList: String, CaseIterable, Sendable { case projects = "Projects", apps = "Apps", windows = "Windows", sites = "Sites" }

public struct ProjectRange: Identifiable, Equatable, Hashable, Sendable {
    public let start: Double
    public let end: Double
    public var id: String { "\(start)-\(end)" }
    public init(start: Double, end: Double) { self.start = start; self.end = end }
}

/// Free time inside ranges: the parts no existing timer segment holds, clipped to `now`,
/// each at least `minimum` seconds. Assigning screen time to a task logs these.
public enum ProjectFreeTime {
    public static func segments(in ranges: [ProjectRange], taken: [ProjectTimerSession], now: Date, minimum: Double = 60) -> [ProjectTimerSegment] {
        let limit = now.timeIntervalSince1970
        let held = taken.flatMap { $0.segments.map { ($0.start.timeIntervalSince1970, ($0.end ?? now).timeIntervalSince1970) } }.sorted { $0.0 < $1.0 }
        var free: [(Double, Double)] = []
        for range in ranges.sorted(by: { $0.start < $1.start }) {
            var cursor = max(range.start, free.last?.1 ?? -.infinity)
            let end = min(range.end, limit)
            for (a, b) in held where b > cursor && a < end {
                if a > cursor { free.append((cursor, a)) }
                cursor = max(cursor, b)
            }
            if end > cursor { free.append((cursor, end)) }
        }
        return free.filter { $0.1 - $0.0 >= minimum }
            .map { ProjectTimerSegment(start: Date(timeIntervalSince1970: $0.0), end: Date(timeIntervalSince1970: $0.1)) }
    }
}

extension ProjectRule.Kind {
    public var label: String {
        switch self { case .app: "App"; case .title: "Title contains"; case .site: "Site"; case .repo: "Git repo"; case .path: "File path" }
    }
    public var hint: String {
        switch self {
        case .app: "Bundle id or app name, for example com.granola.app or Granola"
        case .title: "Words in the window title, for example Problem set"
        case .site: "A host, or host and path, for example webwork.jhu.edu or github.com/jhu-ip/"
        case .repo: "A git remote prefix, for example github.com/jhu-ip/"
        case .path: "A file or folder path prefix, for example ~/Vault/Calc III/"
        }
    }
}
