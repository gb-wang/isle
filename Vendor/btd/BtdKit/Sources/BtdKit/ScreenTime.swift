import Foundation

public struct TrackerSettings: Codable, Sendable {
    public var idleMinutes: Int? = 15
    public var recordTitles: Bool? = false
    public var recordWebsites: Bool? = false
    public var excludedApps: [String]? = []
    /// Optional signals for project rules, each off until turned on (docs/PROJECTS.md).
    /// Page paths also need website hosts.
    public var recordPagePaths: Bool? = false
    public var recordObsidianNotes: Bool? = false
    public var findOpenDocuments: Bool? = false
    public var matchGitRepos: Bool? = false
    /// The whole page address, query and fragment included. On unless turned off; needs website hosts.
    public var recordFullURLs: Bool? = true
    /// The focused control's role and name, read through Accessibility. On unless turned off; needs window titles.
    public var recordFocusedElement: Bool? = true
    public var idleThreshold: TimeInterval { TimeInterval(max(1, idleMinutes ?? 15) * 60) }
    public init() {}
}
public struct ScreenSpan: Codable, Sendable, Identifiable {
    public var id: String { "\(start)|\(bundleId)|\(end)" }
    public var start: Double
    public var end: Double
    public var bundleId: String
    public var appName: String
    public var title: String?
    public var path: String?
    public var domain: String?
    /// Page host and path without query, the git remote of the open file, and no input during the span.
    /// Optional until the recorder sends them; project rules read them (see ProjectAttribution).
    public var page: String?
    public var repo: String?
    /// The whole page address and the focused control's name; optional recorder signals.
    public var url: String?
    public var element: String?
    public var idle: Bool?
    public init(_ span: ActivitySpan) {
        start = span.start.timeIntervalSince1970; end = span.end.timeIntervalSince1970
        bundleId = span.bundleID; appName = span.appName; title = span.title; path = span.path; domain = span.domain
        page = span.page; repo = span.repo; url = span.url; element = span.element; idle = span.idle == true ? true : nil
    }
}
public struct ScreenTotal: Codable, Sendable, Identifiable {
    public var id: String { bundleId + "|" + key }
    public var key: String
    public var label: String
    public var bundleId: String
    public var category: String
    public var seconds: Double
}
public struct ScreenSummary: Codable, Sendable {
    public var total: Double
    public var spanCount: Int
    public var categories: [String: Double]
    public var hourly: [[String: Double]]
    public var apps: [ScreenTotal]
    public var domains: [ScreenTotal]
    public var switches: Int
    public var windows: [ScreenTotal]? = nil
}
public struct ScreenBlock: Codable, Sendable, Identifiable {
    public var id: Double { start }
    public var start: Double
    public var end: Double
    public var bundleId: String
    public var category: String
    public var summary: String
    public var activeSeconds: Double
}
public struct ScreenInsight: Codable, Sendable, Identifiable {
    public var id: String
    public var title: String
    public var detail: String
}
public struct ScreenDay: Codable, Sendable {
    public var date: String
    public var dayStart: Double?
    public var dayEnd: Double?
    public var timeZone: String?
    public var summary: ScreenSummary?
    public var spans: [ScreenSpan]
    /// Stretches with no input. Never in the summary, blocks or insights; only projects read them.
    public var idle: [ScreenSpan]?
    public var blocks: [ScreenBlock]
    public var insights: [ScreenInsight]
    /// Activity and idle stretches together, idle ones marked, as project attribution reads them.
    /// `AttributedPiece.span` indexes this array.
    public var attributableSpans: [ScreenSpan] {
        spans + (idle ?? []).map { var span = $0; span.idle = true; return span }
    }
}
public struct ScreenOverview: Codable, Sendable {
    public struct Day: Codable, Sendable, Identifiable {
        public var id: String { date }
        public var date: String
        public var summary: ScreenSummary
        public init(date: String, summary: ScreenSummary) { self.date = date; self.summary = summary }
    }
    public var days: [Day]
    public init(days: [Day]) { self.days = days }
}
public struct ScreenUpload: Codable, Sendable {
    public var deviceId: String
    public var deviceName: String
    public var trackerVersion = "0.1.0"
    public var date: String
    public var timeZone: String
    public var dayStart: Int
    public var dayEnd: Int
    public var spans: [ScreenSpan]
    /// Idle stretches, sent apart so the server's summaries never count them.
    public var idle: [ScreenSpan]?
    public init(deviceId: String, deviceName: String, date: Date, spans: [ActivitySpan], calendar: Calendar = .current) {
        self.deviceId = deviceId; self.deviceName = deviceName
        self.date = DayKey.string(for: date, calendar: calendar)
        timeZone = calendar.timeZone.identifier
        let start = calendar.startOfDay(for: date)
        dayStart = Int(start.timeIntervalSince1970)
        dayEnd = Int((calendar.date(byAdding: .day, value: 1, to: start) ?? start.addingTimeInterval(86400)).timeIntervalSince1970)
        self.spans = ScreenSpan.projected(spans.filter { !$0.isIdle }, from: Double(dayStart), to: Double(dayEnd))
        let idle = ScreenSpan.projected(spans.filter(\.isIdle), from: Double(dayStart), to: Double(dayEnd))
        // Activity wins where the two overlap, so the server's no-overlap check holds.
        let quiet = idle.flatMap { ScreenSpan.subtracting(self.spans, from: $0) }
        self.idle = quiet.isEmpty ? nil : quiet
    }
}

public extension ScreenDay {
    static func local(date: Date, spans: [ActivitySpan], calendar: Calendar = .current) -> ScreenDay {
        let dayStart = calendar.startOfDay(for: date)
        let dayEnd = calendar.date(byAdding: .day, value: 1, to: dayStart) ?? dayStart.addingTimeInterval(86400)
        let valid = spans.filter { !["com.apple.loginwindow","com.apple.ScreenSaver.Engine","com.apple.screensaver"].contains($0.bundleID) && $0.start.timeIntervalSince1970.isFinite && $0.end.timeIntervalSince1970.isFinite }
        let input = ScreenSpan.projected(valid.filter { !$0.isIdle }, from: dayStart.timeIntervalSince1970, to: dayEnd.timeIntervalSince1970)
        let idle = ScreenSpan.projected(valid.filter(\.isIdle), from: dayStart.timeIntervalSince1970, to: dayEnd.timeIntervalSince1970)
            .flatMap { ScreenSpan.subtracting(input, from: $0) }
        var apps: [String: ScreenTotal] = [:], domains: [String: ScreenTotal] = [:], windows: [String: ScreenTotal] = [:]
        var categories: [String: Double] = [:]
        var hourly = Array(repeating: [String: Double](), count: 24)
        let total = input.reduce(0) { $0 + max(0, $1.end - $1.start) }
        for span in input {
            let seconds = max(0, span.end - span.start)
            let category = ScreenClassifier.category(span)
            categories[category, default: 0] += seconds
            var app = apps[span.bundleId] ?? ScreenTotal(key: span.bundleId, label: span.appName, bundleId: span.bundleId, category: category, seconds: 0)
            app.seconds += seconds; apps[span.bundleId] = app
            let title = span.title ?? span.appName, windowKey = span.bundleId + "|" + title
            var window = windows[windowKey] ?? ScreenTotal(key:title,label:title,bundleId:span.bundleId,category:category,seconds:0)
            window.seconds += seconds; windows[windowKey] = window
            if let host = span.domain {
                var site = domains[host] ?? ScreenTotal(key: host, label: host, bundleId: span.bundleId, category: category, seconds: 0)
                site.seconds += seconds; domains[host] = site
            }
            var start = Date(timeIntervalSince1970: span.start)
            let end = Date(timeIntervalSince1970: span.end)
            while start < end {
                let hour = calendar.component(.hour, from: start)
                let boundary = calendar.dateInterval(of: .hour, for: start)?.end ?? start.addingTimeInterval(3600)
                let stop = min(end, boundary)
                hourly[hour][category, default: 0] += stop.timeIntervalSince(start); start = stop
            }
        }
        let start = calendar.startOfDay(for: date)
        let summary = ScreenSummary(total: total, spanCount: input.count, categories: categories, hourly: hourly,
            apps: apps.values.sorted { $0.seconds > $1.seconds }, domains: domains.values.sorted { $0.seconds > $1.seconds }, switches: zip(input,input.dropFirst()).filter { $0.bundleId != $1.bundleId && $1.start - $0.end < 300 }.count,windows:windows.values.sorted { $0.seconds > $1.seconds })
        let stats = ScreenActivityStats(spans: input)
        var insights: [ScreenInsight] = []
        if let focus = stats.longestFocus {
            insights.append(ScreenInsight(id: "longest-focus", title: "\(Int(focus.seconds / 60)) minutes of unbroken focus", detail: "Code, writing, design and research, with short interruptions allowed."))
        }
        let deep = stats.focusSessions.filter { $0.seconds >= 1500 }.count
        if deep > 0 { insights.append(ScreenInsight(id: "deep-work", title: "\(deep) deep work sessions", detail: "Focus stretches of 25 minutes or more.")) }
        if summary.switches > 0 { insights.append(ScreenInsight(id: "switches", title: "\(summary.switches) app switches", detail: "\(Int(Double(summary.switches) / max(1, total / 3600))) switches per active hour.")) }
        return ScreenDay(date: DayKey.string(for: date, calendar: calendar), dayStart: start.timeIntervalSince1970,
            dayEnd: calendar.date(byAdding: .day, value: 1, to: start)?.timeIntervalSince1970, timeZone: calendar.timeZone.identifier,
            summary: summary, spans: input, idle: idle.isEmpty ? nil : idle, blocks: ScreenBlock.group(input), insights: insights)
    }
}

public extension ScreenBlock {
    static func group(_ input: [ScreenSpan]) -> [ScreenBlock] {
        var groups: [[ScreenSpan]] = []
        for span in input.sorted(by: { $0.start < $1.start }) {
            if let last = groups.last?.last, let first = groups.last?.first,
               span.start - last.end < 300, last.end - first.start < 3600 { groups[groups.count-1].append(span) }
            else { groups.append([span]) }
        }
        return groups.compactMap { spans in
            guard let first = spans.first else { return nil }
            var totals: [String: Double] = [:]
            for span in spans { totals[span.bundleId,default:0] += max(0,span.end-span.start) }
            let apps = totals.sorted { $0.value == $1.value ? $0.key.localizedCaseInsensitiveCompare($1.key) == .orderedAscending : $0.value > $1.value }
            guard let topId = apps.first?.key, let top = spans.first(where: { $0.bundleId == topId }) else { return nil }
            let summary = apps.prefix(3).compactMap { app -> String? in
                let matching = spans.filter { $0.bundleId == app.key }
                guard let name = matching.first?.appName else { return nil }
                var titles: [String: Double] = [:]
                for span in matching {
                    guard var title = span.title?.trimmingCharacters(in:.whitespacesAndNewlines), !title.isEmpty else { continue }
                    for separator in [" — "," - "," – "] {
                        if let range = title.range(of:separator,options:.backwards) {
                            let tail = title[range.upperBound...].lowercased(), appName = name.lowercased()
                            if !tail.isEmpty && (tail.contains(appName) || appName.contains(tail)) { title = String(title[..<range.lowerBound]) }
                        }
                    }
                    if !title.isEmpty { titles[title,default:0] += max(0,span.end-span.start) }
                }
                let labels = titles.sorted { $0.value == $1.value ? $0.key.localizedCaseInsensitiveCompare($1.key) == .orderedAscending : $0.value > $1.value }.prefix(2).map(\.key)
                return labels.isEmpty ? name : name + ": " + labels.joined(separator:", ")
            }.joined(separator:"; ")
            return ScreenBlock(start:first.start,end:spans.map(\.end).max() ?? first.end,bundleId:topId,category:ScreenClassifier.category(top),summary:summary,activeSeconds:spans.reduce(0) { $0 + max(0,$1.end-$1.start) }.rounded())
        }
    }
}

public extension ScreenSummary {
    static func merge(_ values: [ScreenSummary]) -> ScreenSummary? {
        guard !values.isEmpty else { return nil }
        var categories: [String:Double] = [:], hourly = Array(repeating:[String:Double](),count:24)
        func totals(_ items:[ScreenTotal]) -> [ScreenTotal] {
            var result: [String:ScreenTotal] = [:]
            for item in items { var next = result[item.id] ?? item; if result[item.id] != nil { next.seconds += item.seconds }; result[item.id] = next }
            return result.values.sorted { $0.seconds > $1.seconds }
        }
        for value in values {
            for (key,count) in value.categories { categories[key,default:0] += count }
            for (hour,counts) in value.hourly.enumerated() where hour < 24 { for (key,count) in counts { hourly[hour][key,default:0] += count } }
        }
        return ScreenSummary(total:values.reduce(0) { $0+$1.total },spanCount:values.reduce(0) { $0+$1.spanCount },categories:categories,hourly:hourly,
            apps:totals(values.flatMap(\.apps)),domains:totals(values.flatMap(\.domains)),switches:values.reduce(0) { $0+$1.switches },windows:totals(values.flatMap { $0.windows ?? [] }))
    }
}
