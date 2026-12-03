// Ported from bkemo under GPLv3; upstream Blinko credit retained.
import Foundation

/// Spans on disk: one JSON line per span in a file per day, plus the span still open.
/// Recording never depends on the network; sync reads these files later.
public struct ActivityStore: Sendable {
    public let directory: URL

    public init(directory: URL) {
        self.directory = directory
    }

    func fileURL(for day: Date, calendar: Calendar = .current) -> URL {
        directory.appending(path: DayKey.string(for: day, calendar: calendar) + ".jsonl")
    }

    var currentURL: URL { directory.appending(path: "current.json") }

    static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        encoder.outputFormatting = .sortedKeys
        return encoder
    }()

    static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        return decoder
    }()

    /// Appends a finished span to the file of each day it covers.
    public func append(_ span: ActivitySpan, calendar: Calendar = .current) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for part in span.splitByDay(calendar: calendar) where part.duration >= 1 {
            var line = try Self.encoder.encode(part)
            line.append(0x0A)
            let url = fileURL(for: part.start, calendar: calendar)
            if let handle = try? FileHandle(forWritingTo: url) {
                defer { try? handle.close() }
                try handle.seekToEnd()
                try handle.write(contentsOf: line)
            } else {
                try line.write(to: url, options: .atomic)
            }
        }
    }

    /// Records the span in progress, so readers see time up to now.
    public func setCurrent(_ span: ActivitySpan?) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        if let span {
            try Self.encoder.encode(span).write(to: currentURL, options: .atomic)
        } else {
            try? FileManager.default.removeItem(at: currentURL)
        }
    }

    /// Every span on `day`, including the open one, clipped to the day and sorted.
    public func spans(on day: Date, calendar: Calendar = .current) -> [ActivitySpan] {
        let start = calendar.startOfDay(for: day)
        let end = calendar.date(byAdding: .day, value: 1, to: start)!
        var spans: [ActivitySpan] = []
        if let data = try? Data(contentsOf: fileURL(for: day, calendar: calendar)) {
            // A line being written right now may be cut short; skip what doesn't decode.
            for line in data.split(separator: 0x0A) {
                if let span = try? Self.decoder.decode(ActivitySpan.self, from: line) { spans.append(span) }
            }
        }
        if let data = try? Data(contentsOf: currentURL), let open = try? Self.decoder.decode(ActivitySpan.self, from: data),
           open.end > start, open.start < end {
            spans.append(open)
        }
        return spans
            .compactMap { span in
                var span = span
                span.start = max(span.start, start)
                span.end = min(span.end, end)
                return span.duration > 0 ? span : nil
            }
            .sorted { $0.start < $1.start }
    }

    /// Each recorded day with when its data last changed. Today also counts the open span.
    public func days(calendar: Calendar = .current, now: Date = .now) -> [(key: String, date: Date, modified: Date)] {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        let current = (try? currentURL.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
        let todayKey = DayKey.string(for: now, calendar: calendar)
        var days: [(key: String, date: Date, modified: Date)] = []
        var keys = Set<String>()
        for file in files where file.pathExtension == "jsonl" {
            let key = file.deletingPathExtension().lastPathComponent
            guard let date = DayKey.date(from: key, calendar: calendar),
                  var modified = (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
            else { continue }
            if key == todayKey, let current { modified = max(modified, current) }
            days.append((key, date, modified))
            keys.insert(key)
        }
        // Early in the day only the open span exists.
        if !keys.contains(todayKey), let current, let today = DayKey.date(from: todayKey, calendar: calendar) {
            days.append((todayKey, today, current))
        }
        return days.sorted { $0.key < $1.key }
    }

    /// Recorded seconds on `day`, open span included.
    public func total(on day: Date, calendar: Calendar = .current) -> TimeInterval {
        spans(on: day, calendar: calendar).reduce(0) { $0 + $1.duration }
    }

    /// Deletes day files older than `days`, but only ones already uploaded.
    public func prune(keepingDays days: Int, uploaded: Set<String>, calendar: Calendar = .current, now: Date = .now) {
        guard let cutoff = calendar.date(byAdding: .day, value: -days, to: calendar.startOfDay(for: now)) else { return }
        let cutoffKey = DayKey.string(for: cutoff, calendar: calendar)
        for day in self.days(calendar: calendar, now: now) where day.key < cutoffKey && uploaded.contains(day.key) {
            try? FileManager.default.removeItem(at: fileURL(for: day.date, calendar: calendar))
        }
    }

    /// When the tracker last wrote anything, to tell whether it's running.
    public var lastWrite: Date? {
        [currentURL, fileURL(for: .now)]
            .compactMap { try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate }
            .max()
    }
}
