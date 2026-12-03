import Foundation

/// The full day report behind Screen time insights: a score, the day in
/// periods, notes for tomorrow and badges.
///
/// Every word is computed from the recorded day on this device. No AI writes
/// any of it, and the report says so; an AI written report stays a separate,
/// unavailable integration (docs/BTD.md).
public struct ScreenDayReport: Codable, Sendable {
    public struct Period: Codable, Sendable, Identifiable {
        public var id: Double { start }
        public let start: Double
        public let end: Double
        public let activeSeconds: Double
        public let category: String
        public let emoji: String
        public let title: String
        public let summary: String
        public let score: Int
        public var best = false
    }
    public struct Badge: Codable, Sendable, Identifiable, Equatable {
        public let id: String
        public let emoji: String
        public let title: String
        /// How to earn it, shown while the badge is still locked.
        public let rule: String
        /// What earned it today; equal to `rule` in the catalog.
        public var detail: String
    }
    public struct Persona: Codable, Sendable, Equatable {
        public let emoji: String
        public let title: String
    }
    /// One quarter hour of the activity curve; `level` is the active share, 0...1.
    public struct Point: Codable, Sendable {
        public let time: Double
        public let level: Double
        public let period: Int?
    }

    public let date: String
    public let timeZone: String?
    public let score: Int
    public let persona: Persona
    public let emoji: String
    public let headline: String
    public let summary: String
    public let total: Double
    public let focusShare: Double
    /// Today minus the median of earlier recorded days; nil without three of them.
    public let usualDelta: Double?
    public let tasksDone: Int
    public let longestFocus: Double
    public let periods: [Period]
    public let curve: [Point]
    public let axisStart: Double
    public let axisEnd: Double
    /// The middle of the longest break between sittings, for the curve.
    public let breakMark: Double?
    public let wentWell: [String]
    public let tomorrow: [String]
    public let badges: [Badge]
    public let locked: [Badge]
    /// The model that wrote the prose; nil when every word is computed.
    public var writtenBy: String? = nil
    public var writtenAt: String? = nil
    public static let author = "Computed from recorded activity. No AI wrote this report."

    public var isEmpty: Bool { total < 60 }
}

/// The server's day report: computed for every client, with AI prose once written.
public struct ScreenReportResponse: Codable, Sendable {
    public var report: ScreenDayReport
    /// ready, failed, capped, pending or off.
    public var status: String
    public var error: String?
    /// Where the day's time went by project, from the server; nil offline.
    public var projects: [ReportProject]?
    public init(report: ScreenDayReport, status: String, error: String? = nil, projects: [ReportProject]? = nil) {
        self.report = report; self.status = status; self.error = error; self.projects = projects
    }
}

public struct ReportProject: Codable, Sendable, Hashable {
    public struct Task: Codable, Sendable, Hashable { public var title: String; public var minutes: Int }
    public var project: String
    public var minutes: Int
    public var tasks: [Task]
}

public extension ScreenDayReport {
    static let focusCategories: Set<String> = ["code", "writing", "design", "research"]

    static let catalog: [Badge] = [
        Badge(id: "deep-diver", emoji: "🤿", title: "Deep Diver", rule: "90 minutes of unbroken focus", detail: ""),
        Badge(id: "in-the-flow", emoji: "🌊", title: "In the Flow", rule: "Three focus sessions of 25 minutes or more", detail: ""),
        Badge(id: "focus-first", emoji: "🧠", title: "Focus First", rule: "60% focused across three hours or more", detail: ""),
        Badge(id: "maker", emoji: "🛠️", title: "Maker", rule: "Two hours of code, writing or design", detail: ""),
        Badge(id: "bookworm", emoji: "📚", title: "Bookworm", rule: "An hour of reading and research", detail: ""),
        Badge(id: "single-tasker", emoji: "🎯", title: "Single-tasker", rule: "Under 20 app switches an hour across two hours", detail: ""),
        Badge(id: "early-bird", emoji: "🐦", title: "Early Bird", rule: "20 minutes of focus before 8 am", detail: ""),
        Badge(id: "night-owl", emoji: "🦉", title: "Night Owl", rule: "An hour at the Mac after 10 pm", detail: ""),
        Badge(id: "break-taker", emoji: "☕", title: "Break Taker", rule: "A 30 minute break in a day of two hours or more", detail: ""),
        Badge(id: "finisher", emoji: "✅", title: "Finisher", rule: "Three tasks done in one day", detail: ""),
        Badge(id: "light-touch", emoji: "🌿", title: "Light Touch", rule: "Under three hours at the Mac", detail: ""),
    ]

    /// - Parameters:
    ///   - history: totals of earlier days; their median total is "your usual".
    ///   - tasksDone: tasks finished on this day.
    init(day: ScreenDay, history: [Double] = [], tasksDone: Int = 0) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = day.timeZone.flatMap(TimeZone.init(identifier:)) ?? .current
        let spans = day.spans.filter {
            $0.end > $0.start && !["com.apple.loginwindow", "com.apple.ScreenSaver.Engine", "com.apple.screensaver"].contains($0.bundleId)
        }.sorted { $0.start < $1.start }
        let facts = Facts(spans, calendar: calendar)
        let total = facts.total
        let clock = Self.clock(calendar)

        // Periods: sittings split by breaks of half an hour, at most six.
        var groups: [[ScreenSpan]] = []
        for span in spans {
            if let last = groups.last?.map(\.end).max(), span.start - last < 1800 { groups[groups.count - 1].append(span) }
            else { groups.append([span]) }
        }
        func active(_ group: [ScreenSpan]) -> Double { group.reduce(0) { $0 + $1.end - $1.start } }
        func gap(_ i: Int) -> Double { groups[i + 1][0].start - (groups[i].map(\.end).max() ?? 0) }
        while groups.count > 1 {
            let tiny = groups.indices.first { active(groups[$0]) < 600 }
            guard groups.count > 6 || tiny != nil else { break }
            let join: Int
            if let tiny { join = tiny == 0 ? 0 : tiny == groups.count - 1 ? tiny - 1 : (gap(tiny - 1) <= gap(tiny) ? tiny - 1 : tiny) }
            else { join = (0..<(groups.count - 1)).min { gap($0) < gap($1) } ?? 0 }
            groups[join] += groups.remove(at: join + 1)
        }
        var periods = groups.map { group -> Period in
            let part = Facts(group, calendar: calendar)
            let start = group[0].start, end = group.map(\.end).max() ?? start
            let ranked = part.categories.sorted { $0.value > $1.value }
            let top = ranked.first?.key ?? "other"
            let hour = calendar.component(.hour, from: Date(timeIntervalSince1970: start))
            var title = Self.partOfDay(hour) + " " + Self.noun(top)
            if ranked.count > 1, ranked[1].value >= part.total * 0.25 { title += " and " + Self.noun(ranked[1].key) }
            var summary = "Mostly " + Self.list(part.apps.prefix(3).map(\.name)) + ". \(Int((part.focusShare * 100).rounded()))% focused, \(Self.switches(part.switches))."
            if part.longest >= 1500 { summary += " Longest focus \(Self.duration(part.longest))." }
            let night = hour >= 21 || hour < 5
            return Period(start: start, end: end, activeSeconds: part.total, category: top,
                          emoji: night && !Self.focusCategories.contains(top) ? "🌙" : Self.emoji(top),
                          title: title, summary: summary, score: part.score)
        }
        // "Best" is weighted toward substance: a 20 minute burst should not win.
        if periods.count > 1, let best = periods.indices.max(by: {
            Double(periods[$0].score) * min(1, periods[$0].activeSeconds / 3600) < Double(periods[$1].score) * min(1, periods[$1].activeSeconds / 3600)
        }) { periods[best].best = true }

        // The curve: quarter hours from the first to the last active hour.
        let first = spans.first?.start ?? day.dayStart ?? 0, last = spans.map(\.end).max() ?? first
        let axisStart = calendar.dateInterval(of: .hour, for: Date(timeIntervalSince1970: first))?.start.timeIntervalSince1970 ?? first
        var axisEnd = calendar.dateInterval(of: .hour, for: Date(timeIntervalSince1970: max(first, last - 1)))?.end.timeIntervalSince1970 ?? last
        axisEnd = max(axisEnd, axisStart + 4 * 3600)
        var curve: [Point] = []
        var cursor = 0
        for time in stride(from: axisStart, to: axisEnd, by: 900) {
            while cursor < spans.count && spans[cursor].end <= time { cursor += 1 }
            var seconds = 0.0, index = cursor
            while index < spans.count && spans[index].start < time + 900 {
                seconds += max(0, min(spans[index].end, time + 900) - max(spans[index].start, time)); index += 1
            }
            let middle = time + 450
            curve.append(Point(time: time, level: min(1, seconds / 900),
                               period: periods.firstIndex { $0.start - 450 <= middle && middle <= $0.end + 450 }))
        }

        let usual: Double? = {
            let totals = history.filter { $0 >= 1800 }.sorted()
            return totals.count >= 3 ? totals[totals.count / 2] : nil
        }()
        let breakStretch = ScreenActivityStats(spans: spans).longestBreak
        let late = facts.lastHour >= 23 || (day.dayEnd.map { last >= $0 - 1800 } ?? false)

        // Persona and headline.
        let persona: Persona
        if facts.nightSeconds >= 3600 && facts.nightSeconds >= total * 0.25 { persona = Persona(emoji: "🦉", title: "Night owl") }
        else if facts.firstHour < 7 && facts.morningSeconds >= total * 0.3 { persona = Persona(emoji: "🐦", title: "Early bird") }
        else if facts.longest >= 5400 { persona = Persona(emoji: "🤿", title: "Deep diver") }
        else if facts.perHour >= 60 { persona = Persona(emoji: "🤹", title: "Juggler") }
        else { persona = Persona(emoji: "🌤️", title: "Steady pace") }
        let ranked = facts.categories.sorted { $0.value > $1.value }
        let top = ranked.first?.key ?? "other"
        let headline: String
        if total < 1800 { headline = "A quiet day at the Mac" }
        else if let dayTop = facts.daytime.max(by: { $0.value < $1.value }), let eveningTop = facts.evening.max(by: { $0.value < $1.value }),
                dayTop.value >= 3600, eveningTop.value >= 3600, Self.noun(dayTop.key) != Self.noun(eveningTop.key) {
            headline = Self.noun(dayTop.key).capitalizedFirst + " by day, " + Self.noun(eveningTop.key) + " by night"
        } else if ranked.count > 1, ranked[1].value >= total * 0.25 {
            headline = "A day of " + Self.noun(top) + " and " + Self.noun(ranked[1].key)
        } else { headline = "A day of " + Self.noun(top) }

        var summary = "You spent \(Self.duration(total)) at the Mac, and \(Int((facts.focusShare * 100).rounded()))% of it went to focus work."
        if let stretch = facts.longestStretch, stretch.seconds >= 900 {
            summary += " The longest unbroken focus ran \(Self.duration(stretch.seconds)) from \(clock(stretch.start))"
            summary += stretch.app.map { ", mostly in \($0)." } ?? "."
        }
        if let leisure = facts.topLeisure, leisure.seconds >= 2700 { summary += " \(leisure.name) took \(Self.duration(leisure.seconds))." }
        if let usual, abs(total - usual) >= 1800 {
            summary += " That is \(Self.duration(abs(total - usual))) \(total > usual ? "more" : "less") than your usual \(Self.duration(usual))."
        }
        if late { summary += " The day ran late." }

        // Notes.
        var well: [String] = []
        if let stretch = facts.longestStretch, stretch.seconds >= 1500 {
            well.append("\(Self.duration(stretch.seconds)) of unbroken focus from \(clock(stretch.start))" + (stretch.app.map { ", mostly in \($0)" } ?? ""))
        }
        if tasksDone > 0 { well.append("Finished \(tasksDone) \(tasksDone == 1 ? "task" : "tasks")") }
        if facts.deepSessions >= 2 { well.append("\(facts.deepSessions) deep work sessions of 25 minutes or more") }
        if facts.focusShare >= 0.5 && total >= 3600 { well.append("\(Int((facts.focusShare * 100).rounded()))% of the day went to focus work") }
        if let app = facts.topFocusApp, app.seconds >= 1800 { well.append("Gave \(app.name) \(Self.duration(app.seconds)) of focused time") }
        if let pause = breakStretch, pause.seconds >= 1800, total >= 7200 { well.append("Stepped away for \(Self.duration(pause.seconds)) at \(clock(pause.start))") }
        if well.isEmpty && total >= 60 { well.append("Recorded \(Self.duration(total)) to learn from") }

        var next: [String] = []
        if let leisure = facts.topLeisure, leisure.seconds >= 2700 { next.append("\(leisure.name) took \(Self.duration(leisure.seconds)); set it aside during work hours or cap it with a timer") }
        if total >= 3600 && facts.longest < 1500 { next.append("Protect one 45 minute block for focus work") }
        if facts.perHour >= 40 { next.append("Batch messages and tabs; the day had \(Int(facts.perHour.rounded())) app switches an hour") }
        if late { next.append("Wind down by midnight so the next day starts fresher") }
        if let usual, total - usual >= 7200 { next.append("Today ran \(Self.duration(total - usual)) past your usual; plan a shorter day") }
        if let best = periods.first(where: \.best), best.score >= 50 { next.append("Start focus work around \(clock(best.start)), when your best period began") }
        if next.isEmpty && total >= 60 { next.append("Pick tomorrow's first focus task tonight") }

        // Badges.
        var earned: [String: String] = [:]
        if facts.longest >= 5400 { earned["deep-diver"] = "\(Self.duration(facts.longest)) without breaking focus" }
        if facts.deepSessions >= 3 { earned["in-the-flow"] = "\(facts.deepSessions) focus sessions of 25 minutes or more" }
        if total >= 3 * 3600 && facts.focusShare >= 0.6 { earned["focus-first"] = "\(Int((facts.focusShare * 100).rounded()))% focused across \(Self.duration(total))" }
        let making = ["code", "writing", "design"].reduce(0) { $0 + (facts.categories[$1] ?? 0) }
        if making >= 7200 { earned["maker"] = "\(Self.duration(making)) of code, writing and design" }
        if (facts.categories["research"] ?? 0) >= 3600 { earned["bookworm"] = "\(Self.duration(facts.categories["research"] ?? 0)) of reading and research" }
        if total >= 7200 && facts.perHour < 20 { earned["single-tasker"] = "\(Self.switches(Int(facts.perHour.rounded()))) an hour" }
        if facts.earlyFocus >= 1200 { earned["early-bird"] = "\(Self.duration(facts.earlyFocus)) of focus before 8 am" }
        if facts.lateSeconds >= 3600 { earned["night-owl"] = "\(Self.duration(facts.lateSeconds)) at the Mac after 10 pm" }
        if let pause = breakStretch, pause.seconds >= 1800, total >= 7200 { earned["break-taker"] = "A \(Self.duration(pause.seconds)) break at \(clock(pause.start))" }
        if tasksDone >= 3 { earned["finisher"] = "\(tasksDone) tasks done" }
        if total >= 1800 && total < 3 * 3600 { earned["light-touch"] = "\(Self.duration(total)) at the Mac" }

        self.date = day.date
        self.timeZone = day.timeZone
        self.score = facts.score
        self.persona = persona
        self.emoji = Self.emoji(top)
        self.headline = headline
        self.summary = total < 60 ? "Nothing was recorded on this day." : summary
        self.total = total
        self.focusShare = facts.focusShare
        self.usualDelta = usual.map { total - $0 }
        self.tasksDone = tasksDone
        self.longestFocus = facts.longest
        self.periods = periods
        self.curve = curve
        self.axisStart = axisStart
        self.axisEnd = axisEnd
        self.breakMark = breakStretch.flatMap { $0.seconds >= 1200 ? ($0.start + $0.end) / 2 : nil }
        self.wentWell = Array(well.prefix(3))
        self.tomorrow = Array(next.prefix(3))
        self.badges = Self.catalog.compactMap { badge in earned[badge.id].map { var b = badge; b.detail = $0; return b } }
        self.locked = Self.catalog.filter { earned[$0.id] == nil }.map { var b = $0; b.detail = b.rule; return b }
    }
}

/// Measurements shared by the whole day and each period.
private struct Facts {
    struct App { let name: String; let seconds: Double }
    struct Stretch { let start: Double; let seconds: Double; let app: String? }
    var total = 0.0
    var categories: [String: Double] = [:]
    var daytime: [String: Double] = [:]
    var evening: [String: Double] = [:]
    var apps: [App] = []
    var topFocusApp: App?
    var topLeisure: App?
    var switches = 0
    var focusShare: Double { total > 0 ? ScreenDayReport.focusCategories.reduce(0) { $0 + (categories[$1] ?? 0) } / total : 0 }
    var perHour: Double { Double(switches) / max(0.25, total / 3600) }
    var longest = 0.0
    var longestStretch: Stretch?
    var deepSessions = 0
    var nightSeconds = 0.0
    var lateSeconds = 0.0
    var morningSeconds = 0.0
    var earlyFocus = 0.0
    var firstHour = 24
    var lastHour = 0

    /// Focus share carries most of the score, then depth, then calm switching.
    var score: Int {
        guard total >= 60 else { return 0 }
        let value = 55 * focusShare + 25 * min(1, longest / 5400) + 20 * max(0, 1 - perHour / 60)
        return Int(min(100, max(0, value)).rounded())
    }

    init(_ spans: [ScreenSpan], calendar: Calendar) {
        var byApp: [String: (String, Double, String)] = [:]
        for (index, span) in spans.enumerated() {
            let seconds = span.end - span.start
            let category = ScreenClassifier.category(span)
            total += seconds
            categories[category, default: 0] += seconds
            byApp[span.bundleId] = (span.appName, (byApp[span.bundleId]?.1 ?? 0) + seconds, category)
            if index > 0, spans[index - 1].bundleId != span.bundleId, span.start - spans[index - 1].end < 300 { switches += 1 }
            // Split each span at the hours that matter for the time-of-day facts.
            var at = span.start
            while at < span.end {
                let date = Date(timeIntervalSince1970: at)
                let hour = calendar.component(.hour, from: date)
                let stop = min(span.end, calendar.dateInterval(of: .hour, for: date)?.end.timeIntervalSince1970 ?? span.end)
                let part = stop - at
                if hour < 18 { daytime[category, default: 0] += part } else { evening[category, default: 0] += part }
                if hour >= 21 || hour < 4 { nightSeconds += part }
                if hour >= 22 || hour < 4 { lateSeconds += part }
                if hour < 12 { morningSeconds += part }
                if hour < 8 && hour >= 4 && ScreenDayReport.focusCategories.contains(category) { earlyFocus += part }
                firstHour = min(firstHour, hour); lastHour = max(lastHour, hour)
                at = stop
            }
        }
        apps = byApp.values.map { App(name: $0.0, seconds: $0.1) }.sorted { $0.seconds > $1.seconds }
        topFocusApp = byApp.values.filter { ScreenDayReport.focusCategories.contains($0.2) }.max { $0.1 < $1.1 }.map { App(name: $0.0, seconds: $0.1) }
        topLeisure = byApp.values.filter { $0.2 == "leisure" }.max { $0.1 < $1.1 }.map { App(name: $0.0, seconds: $0.1) }
        let stats = ScreenActivityStats(spans: spans)
        deepSessions = stats.focusSessions.filter { $0.seconds >= 1500 }.count
        if let focus = stats.longestFocus {
            longest = focus.seconds
            var inside: [String: Double] = [:]
            for span in spans where span.end > focus.start && span.start < focus.end && ScreenDayReport.focusCategories.contains(ScreenClassifier.category(span)) {
                inside[span.appName, default: 0] += min(span.end, focus.end) - max(span.start, focus.start)
            }
            longestStretch = Stretch(start: focus.start, seconds: focus.seconds, app: inside.max { $0.value < $1.value }?.key)
        }
    }
}

extension ScreenDayReport {
    static func noun(_ category: String) -> String {
        switch category {
        case "code": "code"
        case "writing": "writing"
        case "design": "design"
        case "research": "reading"
        case "communication": "messages"
        case "browsing": "browsing"
        case "leisure": "entertainment"
        case "utilities": "utilities"
        default: "odds and ends"
        }
    }
    static func emoji(_ category: String) -> String {
        switch category {
        case "code": "💻"
        case "writing": "✍️"
        case "design": "🎨"
        case "research": "📚"
        case "communication": "💬"
        case "browsing": "🧭"
        case "leisure": "🎮"
        case "utilities": "🧰"
        default: "✨"
        }
    }
    static func switches(_ n: Int) -> String { "\(n) app \(n == 1 ? "switch" : "switches")" }
    static func partOfDay(_ hour: Int) -> String {
        switch hour {
        case ..<5: "Late night"
        case ..<12: "Morning"
        case ..<17: "Afternoon"
        case ..<21: "Evening"
        default: "Night"
        }
    }
    static func list(_ items: [String]) -> String {
        switch items.count {
        case 0: "nothing"
        case 1: items[0]
        case 2: items[0] + " and " + items[1]
        default: items.dropLast().joined(separator: ", ") + " and " + items[items.count - 1]
        }
    }
    static func duration(_ seconds: Double) -> String {
        let value = max(0, Int(seconds))
        if value < 3600 { return "\(max(1, value / 60))m" }
        return value % 3600 < 60 ? "\(value / 3600)h" : "\(value / 3600)h \(value % 3600 / 60)m"
    }
    static func clock(_ calendar: Calendar) -> (Double) -> String {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "h:mm a"
        format.timeZone = calendar.timeZone
        return { format.string(from: Date(timeIntervalSince1970: $0)) }
    }
}

private extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}
