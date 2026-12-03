import Foundation

// Port of shared/lib/projects.ts (docs/PROJECTS.md). Both engines read
// Tests/BtdKitTests/Fixtures/projects.json and must produce the same result,
// so offline Mac views agree with the server. Keep the two in step.

/// A promoted tag. Its rules end on the day it is archived.
public struct BtdProject: Codable, Sendable, Hashable {
    public var tag: String
    public var color: String
    public var archivedOn: String?
    /// What to show instead of the tag, for example the Plane project's name.
    public var name: String?
    /// The Plane project this one stands for.
    public var planeId: String?
    public init(tag: String, color: String, archivedOn: String? = nil, name: String? = nil, planeId: String? = nil) {
        self.tag = tag; self.color = color; self.archivedOn = archivedOn; self.name = name; self.planeId = planeId
    }
    /// The Plane project's name when there is one, else the tag.
    public var title: String { name?.isEmpty == false ? name! : "#" + tag }
}

public struct ProjectRule: Codable, Sendable, Hashable, Identifiable {
    public enum Kind: String, Codable, Sendable, CaseIterable { case app, title, site, repo, path }
    public var id: String
    public var kind: Kind
    /// A plain, case-insensitive prefix or substring; never a regular expression.
    public var pattern: String
    public var project: String
    /// First and last local day (inclusive); `to` nil means open-ended.
    public var from: String
    public var to: String?
    public var countsWhileIdle: Bool
    public var createdAt: String
    public init(id: String, kind: Kind, pattern: String, project: String, from: String, to: String? = nil, countsWhileIdle: Bool = false, createdAt: String) {
        self.id = id; self.kind = kind; self.pattern = pattern; self.project = project; self.from = from; self.to = to
        self.countsWhileIdle = countsWhileIdle; self.createdAt = createdAt
    }
}

/// A range assigned by hand; a nil project clears automatic attribution there.
public struct ManualPeriod: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var start: Double
    public var end: Double
    public var project: String?
    public var createdAt: String
}

public struct TimerWork: Codable, Sendable, Hashable {
    public struct Segment: Codable, Sendable, Hashable { public var start: Double; public var end: Double }
    public var sessionId: String
    /// The Plane work item the session names, if any.
    public var taskId: String?
    public var project: String?
    public var segments: [Segment]
}

public struct AttributedPiece: Codable, Sendable, Hashable {
    public enum Source: String, Codable, Sendable { case manual, timer, rule, none }
    public enum Flag: String, Codable, Sendable { case leisure, idle }
    public var start: Double
    public var end: Double
    /// Index into the input spans, or nil for timer or manual time with no recording.
    public var span: Int?
    public var category: String?
    public var project: String?
    public var taskId: String?
    public var sessionId: String?
    public var ruleId: String?
    public var periodId: String?
    public var source: Source
    public var flag: Flag?
    /// False for idle time that nothing keeps; such time is in no total.
    public var counted: Bool
    public var seconds: Double { end - start }

    // Absent values are written as null, as the server and TypeScript engine do.
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(start, forKey: .start); try c.encode(end, forKey: .end); try c.encode(span, forKey: .span)
        try c.encode(category, forKey: .category); try c.encode(project, forKey: .project); try c.encode(taskId, forKey: .taskId)
        try c.encode(sessionId, forKey: .sessionId); try c.encode(ruleId, forKey: .ruleId); try c.encode(periodId, forKey: .periodId)
        try c.encode(source, forKey: .source); try c.encode(flag, forKey: .flag); try c.encode(counted, forKey: .counted)
    }
}

public struct ProjectTotal: Codable, Sendable, Hashable {
    public var project: String
    public var seconds: Double
    public var manual: Double
    public var timer: Double
    public var rule: Double
}
public struct TaskTotal: Codable, Sendable, Hashable {
    public var taskId: String
    public var project: String?
    public var seconds: Double
}
public struct CategoryTotal: Codable, Sendable, Hashable {
    public var category: String
    public var seconds: Double
}
public struct LeftOut: Codable, Sendable, Hashable {
    public var leisure: Double
    public var idle: Double
}

public struct DayAttribution: Codable, Sendable, Hashable {
    public var pieces: [AttributedPiece]
    public var projects: [ProjectTotal]
    public var tasks: [TaskTotal]
    /// Counted screen time with no project, by category.
    public var unassigned: [CategoryTotal]
    public var leftOut: LeftOut
    /// Every counted second, once.
    public var total: Double
}

public struct AttributionInput: Codable, Sendable {
    public var date: String
    public var dayStart: Double
    public var dayEnd: Double
    public var spans: [ScreenSpan]
    public var projects: [BtdProject]
    public var rules: [ProjectRule]
    public var periods: [ManualPeriod]
    public var timers: [TimerWork]
}

public enum ProjectAttribution {
    public static func key(_ tag: String) -> String {
        var value = tag.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.hasPrefix("#") { value.removeFirst() }
        return value.lowercased()
    }

    /// Lowercases and strips a scheme and `www.`, so `https://www.GitHub.com/org` matches `github.com/org`.
    public static func normalizeLocation(_ value: String) -> String {
        var s = value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        s = s.replacingOccurrences(of: "^[a-z][a-z0-9+.-]*://", with: "", options: .regularExpression)
        if s.hasPrefix("www.") { s.removeFirst(4) }
        if let cut = s.firstIndex(where: { $0 == "?" || $0 == "#" }) { s = String(s[..<cut]) }
        return s
    }

    /// Higher wins: file path › git repo › site with a path › site › title › app.
    public static func specificity(_ rule: ProjectRule) -> Int {
        switch rule.kind {
        case .path: 5
        case .repo: 4
        case .site: normalizeLocation(rule.pattern).contains("/") ? 3 : 2
        case .title: 1
        case .app: 0
        }
    }

    public static func matches(_ rule: ProjectRule, _ span: ScreenSpan) -> Bool {
        let pattern = rule.pattern.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !pattern.isEmpty else { return false }
        func host(_ host: String, matches wanted: String) -> Bool { host == wanted || host.hasSuffix("." + wanted) }
        switch rule.kind {
        case .app:
            return span.bundleId.lowercased() == pattern || span.appName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == pattern
        case .title:
            return span.title?.lowercased().contains(pattern) == true
        case .site:
            let wanted = normalizeLocation(pattern)
            // Empty strings count as missing, as in the TypeScript engine.
            let page = span.page.flatMap { $0.isEmpty ? nil : normalizeLocation($0) }
            let current: String? = if let page, !page.isEmpty { String(page.split(separator: "/", maxSplits: 1, omittingEmptySubsequences: false)[0]) }
                else { span.domain.flatMap { $0.isEmpty ? nil : normalizeLocation($0) } }
            guard let current, !current.isEmpty else { return false }
            guard let slash = wanted.firstIndex(of: "/") else { return host(current, matches: wanted) }
            guard let page, !page.isEmpty, host(current, matches: String(wanted[..<slash])) else { return false }
            return page.dropFirst(current.count).hasPrefix(wanted[slash...])
        case .repo:
            let wanted = normalizeLocation(pattern)
            return [span.repo, span.page].contains { $0.map { normalizeLocation($0).hasPrefix(wanted) } ?? false }
        case .path:
            return span.path?.lowercased().hasPrefix(pattern) == true
        }
    }

    public static func active(_ rule: ProjectRule, on date: String) -> Bool {
        rule.from <= date && (rule.to.map { date <= $0 } ?? true)
    }

    /// The enabled rule that decides a span on a day. Equal specificity goes to the newest.
    public static func bestRule(_ span: ScreenSpan, rules: [ProjectRule], date: String) -> ProjectRule? {
        var best: ProjectRule?
        for rule in rules where active(rule, on: date) && matches(rule, span) {
            guard let current = best else { best = rule; continue }
            let a = specificity(rule), b = specificity(current)
            if a > b || a == b && (precedes(current.createdAt, rule.createdAt) || current.createdAt == rule.createdAt && precedes(current.id, rule.id)) { best = rule }
        }
        return best
    }

    /// UTF-16 order, as JavaScript compares strings.
    static func precedes(_ a: String, _ b: String) -> Bool { a.utf16.lexicographicallyPrecedes(b.utf16) }

    private struct Interval<Value> { var start: Double; var end: Double; var value: Value }

    /// Values covering each elementary interval, found with one sweep.
    private static func sweep<Value>(_ cuts: [Double], _ items: [Interval<Value>]) -> [[Value]] {
        let sorted = items.enumerated().sorted { ($0.element.start, $0.offset) < ($1.element.start, $1.offset) }.map(\.element)
        var result: [[Value]] = [], next = 0, active: [Interval<Value>] = []
        result.reserveCapacity(max(0, cuts.count - 1))
        for i in 0..<max(0, cuts.count - 1) {
            let start = cuts[i], end = cuts[i + 1]
            while next < sorted.count && sorted[next].start <= start { active.append(sorted[next]); next += 1 }
            active.removeAll { $0.end <= start }
            result.append(active.filter { $0.start < end }.map(\.value))
        }
        return result
    }

    public static func attribute(_ input: AttributionInput) -> DayAttribution {
        func clip<Value>(_ start: Double, _ end: Double, _ value: Value) -> [Interval<Value>] {
            let s = max(start, input.dayStart), e = min(end, input.dayEnd)
            return e > s ? [Interval(start: s, end: e, value: value)] : []
        }
        let projects = Dictionary(input.projects.map { (key($0.tag), $0.tag) }, uniquingKeysWith: { _, b in b })
        let rules = input.rules.filter { projects[key($0.project)] != nil }
        let spans = input.spans.enumerated().flatMap { clip($0.element.start, $0.element.end, $0.offset) }
        // A period for a project that no longer exists (demoted) is ignored, not a clearing.
        let periods = input.periods.filter { $0.project.map { projects[key($0)] != nil } ?? true }.flatMap { clip($0.start, $0.end, $0) }
        let timers = input.timers.flatMap { timer in timer.segments.flatMap { clip($0.start, $0.end, timer) } }
        let cuts = Array(Set(spans.flatMap { [$0.start, $0.end] } + periods.flatMap { [$0.start, $0.end] } + timers.flatMap { [$0.start, $0.end] })).sorted()
        let spansAt = sweep(cuts, spans), periodsAt = sweep(cuts, periods), timersAt = sweep(cuts, timers)
        var ruleOf: [Int: ProjectRule?] = [:]
        func decide(_ index: Int) -> ProjectRule? {
            if let known = ruleOf[index] { return known }
            let rule = bestRule(input.spans[index], rules: rules, date: input.date)
            ruleOf[index] = .some(rule)
            return rule
        }
        func name(_ value: String?) -> String? { value.flatMap { projects[key($0)] } }
        var pieces: [AttributedPiece] = []
        for i in 0..<max(0, cuts.count - 1) {
            let covering = spansAt[i]
            let period = periodsAt[i].reduce(nil as ManualPeriod?) { a, b in
                guard let a else { return b }
                return precedes(a.createdAt, b.createdAt) || a.createdAt == b.createdAt && precedes(a.id, b.id) ? b : a
            }
            let timer = timersAt[i].first
            if covering.isEmpty && period == nil && timer == nil { continue }
            // With overlapping devices, the span with the most specific rule speaks for the moment.
            let primary: Int? = covering.isEmpty ? nil : covering.dropFirst().reduce(covering[0]) { a, b in
                let ra = decide(a), rb = decide(b)
                if let rb, ra == nil || specificity(rb) > specificity(ra!) { return b }
                return a
            }
            let span = primary.map { input.spans[$0] }
            let category = span.map(ScreenClassifier.category)
            var piece = AttributedPiece(start: cuts[i], end: cuts[i + 1], span: primary, category: category, project: nil, taskId: nil, sessionId: nil,
                                        ruleId: nil, periodId: nil, source: .none, flag: nil, counted: true)
            if let period {
                piece.periodId = period.id
                if let project = name(period.project) { piece.project = project; piece.source = .manual }
                else {
                    guard let span else { continue }
                    piece.counted = span.idle != true
                    piece.flag = span.idle == true ? .idle : nil
                }
            } else if let timer {
                piece.sessionId = timer.sessionId; piece.taskId = timer.taskId
                if category == "leisure" { piece.flag = .leisure } else { piece.project = name(timer.project); piece.source = .timer }
            } else {
                let rule = decide(primary!)
                if span!.idle == true && rule?.countsWhileIdle != true { piece.flag = .idle; piece.counted = false }
                else if let rule { piece.project = name(rule.project); piece.ruleId = rule.id; piece.source = .rule }
            }
            if var last = pieces.last, last.end == piece.start, same(last, piece) {
                last.end = piece.end
                pieces[pieces.count - 1] = last
            } else {
                pieces.append(piece)
            }
        }
        return totals(pieces)
    }

    private static func same(_ a: AttributedPiece, _ b: AttributedPiece) -> Bool {
        a.span == b.span && a.project == b.project && a.taskId == b.taskId && a.sessionId == b.sessionId && a.ruleId == b.ruleId
            && a.periodId == b.periodId && a.source == b.source && a.flag == b.flag && a.counted == b.counted
    }

    private static func totals(_ pieces: [AttributedPiece]) -> DayAttribution {
        var projects: [String: ProjectTotal] = [:], tasks: [String: TaskTotal] = [:], unassigned: [String: Double] = [:]
        var leftOut = LeftOut(leisure: 0, idle: 0), total = 0.0
        for p in pieces {
            let seconds = p.seconds
            guard p.counted else { leftOut.idle += seconds; continue }
            total += seconds
            if p.flag == .leisure { leftOut.leisure += seconds }
            if let project = p.project {
                var row = projects[project] ?? ProjectTotal(project: project, seconds: 0, manual: 0, timer: 0, rule: 0)
                row.seconds += seconds
                switch p.source { case .manual: row.manual += seconds; case .timer: row.timer += seconds; case .rule: row.rule += seconds; case .none: break }
                projects[project] = row
            } else if let category = p.category { unassigned[category, default: 0] += seconds }
            if let taskId = p.taskId, p.source == .timer {
                var row = tasks[taskId] ?? TaskTotal(taskId: taskId, project: p.project, seconds: 0)
                row.seconds += seconds
                tasks[taskId] = row
            }
        }
        return sorted(DayAttribution(pieces: pieces, projects: Array(projects.values), tasks: Array(tasks.values),
                                     unassigned: unassigned.map { CategoryTotal(category: $0.key, seconds: $0.value) }, leftOut: leftOut, total: total))
    }

    private static func sorted(_ value: DayAttribution) -> DayAttribution {
        var value = value
        value.projects.sort { $0.seconds != $1.seconds ? $0.seconds > $1.seconds : precedes($0.project, $1.project) }
        value.tasks.sort { $0.seconds != $1.seconds ? $0.seconds > $1.seconds : precedes($0.taskId, $1.taskId) }
        value.unassigned.sort { $0.seconds != $1.seconds ? $0.seconds > $1.seconds : precedes($0.category, $1.category) }
        return value
    }

    /// Adds day totals together, for a week or any range. The result has no pieces.
    public static func merge(_ days: [DayAttribution]) -> DayAttribution {
        var projects: [String: ProjectTotal] = [:], tasks: [String: TaskTotal] = [:], unassigned: [String: Double] = [:]
        var leftOut = LeftOut(leisure: 0, idle: 0), total = 0.0
        for day in days {
            total += day.total; leftOut.leisure += day.leftOut.leisure; leftOut.idle += day.leftOut.idle
            for p in day.projects {
                var row = projects[p.project] ?? ProjectTotal(project: p.project, seconds: 0, manual: 0, timer: 0, rule: 0)
                row.seconds += p.seconds; row.manual += p.manual; row.timer += p.timer; row.rule += p.rule
                projects[p.project] = row
            }
            for t in day.tasks {
                var row = tasks[t.taskId] ?? TaskTotal(taskId: t.taskId, project: t.project, seconds: 0)
                row.seconds += t.seconds
                tasks[t.taskId] = row
            }
            for u in day.unassigned { unassigned[u.category, default: 0] += u.seconds }
        }
        return sorted(DayAttribution(pieces: [], projects: Array(projects.values), tasks: Array(tasks.values),
                                     unassigned: unassigned.map { CategoryTotal(category: $0.key, seconds: $0.value) }, leftOut: leftOut, total: total))
    }
}
