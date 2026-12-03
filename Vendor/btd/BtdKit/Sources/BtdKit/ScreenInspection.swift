import Foundation

/// Exact interval inspection. Clip spans before aggregating so hover details
/// never charge a whole cross-hour window to both hours.
public extension ScreenDay {
    func breakdown(from start: Double, to end: Double, category: String? = nil) -> ScreenSummary? {
        var calendar = Calendar(identifier: .gregorian)
        if let timeZone, let zone = TimeZone(identifier: timeZone) { calendar.timeZone = zone }
        let clipped = spans.compactMap { span -> ActivitySpan? in
            let lower = max(start, span.start), upper = min(end, span.end)
            guard upper > lower, category == nil || ScreenClassifier.category(span) == category else { return nil }
            return ActivitySpan(start: Date(timeIntervalSince1970: lower), end: Date(timeIntervalSince1970: upper),
                bundleID: span.bundleId, appName: span.appName, title: span.title, path: span.path, domain: span.domain)
        }
        return Self.local(date: Date(timeIntervalSince1970: start), spans: clipped, calendar: calendar).summary
    }

    var activityStats: ScreenActivityStats { ScreenActivityStats(spans: spans) }
}

public struct ScreenActivityStats: Sendable {
    public struct Stretch: Sendable {
        public let start: Double
        public var end: Double
        public var seconds: Double { max(0, end - start) }
    }
    public let first: Double?
    public let last: Double?
    public let sittings: [Stretch]
    public let longestBreak: Stretch?
    public let focusSessions: [Stretch]
    public var longestFocus: Stretch? { focusSessions.max { $0.seconds < $1.seconds } }

    public init(spans: [ScreenSpan]) {
        let spans = spans.filter {
            $0.end > $0.start && !["com.apple.loginwindow", "com.apple.ScreenSaver.Engine", "com.apple.screensaver"].contains($0.bundleId)
        }.sorted { $0.start < $1.start }
        first = spans.first?.start
        last = spans.map(\.end).max()
        var sittings: [Stretch] = [], breaks: [Stretch] = [], focus: [Stretch] = []
        var current: Stretch?, lastActive = -Double.infinity
        for span in spans {
            if let previous = sittings.last, span.start - previous.end < 300 {
                sittings[sittings.count - 1].end = max(previous.end, span.end)
            } else {
                if let previous = sittings.last { breaks.append(Stretch(start: previous.end, end: span.start)) }
                sittings.append(Stretch(start: span.start, end: span.end))
            }
            if let session = current, span.start - lastActive >= 300 {
                if session.seconds >= 600 { focus.append(session) }
                current = nil
            }
            if ["code", "writing", "design", "research"].contains(ScreenClassifier.category(span)) {
                current = Stretch(start: current?.start ?? span.start, end: max(current?.end ?? span.end, span.end))
            } else if let session = current, span.end - span.start >= 90 {
                if session.seconds >= 600 { focus.append(session) }
                current = nil
            }
            lastActive = max(lastActive, span.end)
        }
        if let current, current.seconds >= 600 { focus.append(current) }
        self.sittings = sittings
        longestBreak = breaks.max { $0.seconds < $1.seconds }
        focusSessions = focus
    }
}
