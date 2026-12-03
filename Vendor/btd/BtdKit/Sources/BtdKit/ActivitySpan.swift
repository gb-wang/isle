// Ported from bkemo under GPLv3; upstream Blinko credit retained.
import Foundation

/// A tracked stretch of time on the Mac: one app, one window, uninterrupted.
///
/// Stored one JSON line per span with `bundleID` and seconds-since-1970 dates.
public struct ActivitySpan: Codable, Hashable, Sendable {
    public var start: Date
    public var end: Date
    public var bundleID: String
    public var appName: String
    /// The focused window's title (needs Accessibility).
    public var title: String?
    /// The focused window's document, when the app reports one.
    public var path: String?
    /// The page's host in a browser, e.g. `github.com`.
    public var domain: String?
    /// Page host and path, never the query or fragment (see `ScreenLocation.clean`).
    public var page: String?
    /// The git remote of the open file or folder, cleaned like `page`.
    public var repo: String?
    /// The whole page address with its query and fragment, never credentials (see `ScreenLocation.address`).
    public var url: String?
    /// The focused control as Accessibility names it, e.g. `text field: Search`; never what it contains.
    public var element: String?
    /// No keyboard or mouse input during the span. Idle spans upload apart from
    /// activity and count only toward projects (docs/PROJECTS.md).
    public var idle: Bool?

    public init(start: Date, end: Date, bundleID: String, appName: String, title: String? = nil, path: String? = nil, domain: String? = nil,
                page: String? = nil, repo: String? = nil, url: String? = nil, element: String? = nil, idle: Bool? = nil) {
        self.start = start
        self.end = end
        self.bundleID = bundleID
        self.appName = appName
        self.title = title
        self.path = path
        self.domain = domain
        self.page = page
        self.repo = repo
        self.url = url
        self.element = element
        self.idle = idle
    }
    public var isIdle: Bool { idle == true }

    public var duration: TimeInterval { max(0, end.timeIntervalSince(start)) }

    /// Whether `other` is the same activity, so the two can be one span.
    public func continues(_ other: ActivitySpan) -> Bool {
        bundleID == other.bundleID && title == other.title && path == other.path && domain == other.domain
            && page == other.page && repo == other.repo && url == other.url && element == other.element && isIdle == other.isIdle
    }

    /// Splits the span at each midnight it crosses.
    public func splitByDay(calendar: Calendar = .current) -> [ActivitySpan] {
        var parts: [ActivitySpan] = []
        var part = self
        while let midnight = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: part.start)), midnight < part.end {
            var head = part
            head.end = midnight
            parts.append(head)
            part.start = midnight
        }
        parts.append(part)
        return parts
    }
}

/// Host and path only, as the server stores them: no scheme, credentials, query or
/// fragment, and `git@host:org/repo.git` becomes `host/org/repo`. Mirrors `location()`
/// in server/src/screenTime.ts.
public enum ScreenLocation {
    public static func clean(_ value: String) -> String {
        var s = value.trimmingCharacters(in: .whitespacesAndNewlines)
        s = s.replacingOccurrences(of: "^[A-Za-z][A-Za-z0-9+.-]*://", with: "", options: .regularExpression)
        if let cut = s.firstIndex(where: { $0 == "?" || $0 == "#" }) { s = String(s[..<cut]) }
        if let at = s.firstIndex(of: "@"), !s[..<at].contains("/") { s = String(s[s.index(after: at)...]) }
        if let colon = s.firstIndex(of: ":"), colon > s.startIndex, s.firstIndex(of: "/").map({ colon < $0 }) ?? true,
           !(s[s.index(after: colon)...].first?.isNumber ?? false) {
            s.replaceSubrange(colon...colon, with: "/")
        }
        s = s.replacingOccurrences(of: "\\.git/?$", with: "", options: .regularExpression)
        while s.hasSuffix("/") { s.removeLast() }
        return s
    }
}

extension ScreenLocation {
    /// A whole page address as the owner chose to record it: http, https or file only, with
    /// its query and fragment, never credentials. Mirrors `address()` in server/src/screenTime.ts.
    public static func address(_ value: String) -> String? {
        guard var parts = URLComponents(string: value.trimmingCharacters(in: .whitespacesAndNewlines)),
              let scheme = parts.scheme?.lowercased(), ["http", "https", "file"].contains(scheme) else { return nil }
        if scheme != "file", (parts.host ?? "").isEmpty { return nil }
        parts.user = nil; parts.password = nil
        guard let text = parts.string, !text.isEmpty else { return nil }
        return String(text.prefix(4000))
    }

    /// A focused control on one line: its role and name, never its value.
    public static func element(role: String?, name: String?) -> String? {
        func line(_ value: String?) -> String? {
            guard let value else { return nil }
            let flat = value.unicodeScalars.map { CharacterSet.controlCharacters.contains($0) ? " " : String($0) }.joined()
                .split(separator: " ", omittingEmptySubsequences: true).joined(separator: " ")
            return flat.isEmpty ? nil : flat
        }
        guard let role = line(role) else { return nil }
        let text = line(name).map { "\(role): \($0)" } ?? role
        return String(text.prefix(300))
    }
}

/// A day as "2026-10-12", in the calendar of the Mac that recorded it.
public enum DayKey {
    public static func string(for day: Date, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: day)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    public static func date(from key: String, calendar: Calendar = .current) -> Date? {
        let parts = key.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3, key.count == 10 else { return nil }
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }
}

/// Turns recorder samples into spans. A sample that continues the open span extends it;
/// anything else ends it. After the idle threshold, activity ends at the last input
/// and the same window continues as an idle span, which only project attribution reads.
/// Pure, so the recorder's rules are tested apart from the Mac's sampling.
public struct ActivitySpanner: Sendable {
    public private(set) var current: ActivitySpan?
    public let sampleInterval: TimeInterval
    public init(current: ActivitySpan? = nil, sampleInterval: TimeInterval = 2) {
        self.current = current; self.sampleInterval = sampleInterval
    }

    /// An active sample. Returns the span that ended, if any, to store.
    public mutating func record(_ next: ActivitySpan) -> ActivitySpan? {
        let now = next.end
        if var span = current, span.continues(next), now.timeIntervalSince(span.end) < sampleInterval * 5 {
            span.end = now
            current = span
            return nil
        }
        let finished = close(at: min(now, (current?.end ?? now).addingTimeInterval(sampleInterval)))
        current = next
        return finished
    }

    /// No input since `lastInput`. Activity ends there and its window continues as idle.
    /// Returns the span that ended, if any. Without an open span there is no window to keep.
    public mutating func idle(since lastInput: Date, now: Date) -> ActivitySpan? {
        guard let span = current else { return nil }
        if span.isIdle, now.timeIntervalSince(span.end) < sampleInterval * 5 {
            current?.end = now
            return nil
        }
        let start = span.isIdle ? span.end : max(span.start, min(lastInput, span.end))
        let finished = close(at: span.isIdle ? span.end : start)
        var quiet = span
        quiet.start = start; quiet.end = max(start, now); quiet.idle = true
        current = quiet
        return finished
    }

    /// Ends the open span. A span with no length is dropped.
    public mutating func close(at end: Date) -> ActivitySpan? {
        guard var span = current else { return nil }
        current = nil
        span.end = max(span.start, end)
        return span.duration > 0 ? span : nil
    }
}
