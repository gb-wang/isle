import Foundation

/// Disk reads, day aggregation and upload preparation share a background actor.
/// Local recordings are authoritative on the recording Mac; server caches fill gaps.
public actor ScreenTimeRepository {
    private let activity: ActivityStore
    private let directory: URL
    private var cached: [String: (signature: String, day: ScreenDay)] = [:]
    public init(directory: URL) {
        self.directory = directory
        activity = ActivityStore(directory: directory.appendingPathComponent("ScreenTime"))
    }
    public func day(_ date: Date) -> ScreenDay {
        let key = DayKey.string(for: date)
        let file = directory.appendingPathComponent("screen-\(key).json")
        var sources = [activity.fileURL(for: date), file]
        // A live checkpoint cannot invalidate unrelated historical days.
        let start = Calendar.current.startOfDay(for: date)
        let end = Calendar.current.date(byAdding: .day, value: 1, to: start) ?? start.addingTimeInterval(86400)
        if let data = try? Data(contentsOf: activity.currentURL), let current = try? ActivityStore.decoder.decode(ActivitySpan.self, from: data),
           current.start < end, current.end > start { sources.append(activity.currentURL) }
        let signature = sources.map { url in
            let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
            return "\((attributes?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0)|\(attributes?[.size] ?? 0)"
        }.joined(separator: ";")
        if let hit = cached[key], hit.signature == signature { return hit.day }
        let spans = activity.spans(on: date)
        let value = !spans.isEmpty ? ScreenDay.local(date: date, spans: spans)
            : (try? BtdJSON.decoder().decode(ScreenDay.self, from: Data(contentsOf: file))) ?? ScreenDay.local(date: date, spans: [])
        cached[key] = (signature, value)
        // Bound memory when browsing years of history.
        if cached.count > 62 { cached = [key: (signature, value)] }
        return value
    }
    public func snapshot(date: Date, days: Int) -> (day: ScreenDay, overview: ScreenOverview) {
        let selected = day(date)
        let from = Calendar.current.date(byAdding: .day, value: -(days - 1), to: date) ?? date
        let rangeFile = directory.appendingPathComponent("screen-range-\(DayKey.string(for: from))-\(DayKey.string(for: date)).json")
        let saved = (try? BtdJSON.decoder().decode(ScreenOverview.self, from: Data(contentsOf: rangeFile)))?.days ?? []
        let overview = ScreenOverview(days: (0..<days).compactMap { offset in
            guard let date = Calendar.current.date(byAdding: .day, value: offset, to: from) else { return nil }
            let value = day(date)
            guard let summary = value.summary else { return nil }
            // Older range caches can exist without individual day caches.
            if value.spans.isEmpty, summary.total == 0, let remote = saved.first(where: { $0.date == value.date }) { return remote }
            return ScreenOverview.Day(date: value.date, summary: summary)
        })
        return (selected, overview)
    }
    public func save(day: ScreenDay, overview: ScreenOverview, from: Date, to: Date) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try BtdJSON.encoder().encode(day).write(to: directory.appendingPathComponent("screen-\(day.date).json"), options: .atomic)
        let range = "screen-range-\(DayKey.string(for: from))-\(DayKey.string(for: to)).json"
        try BtdJSON.encoder().encode(overview).write(to: directory.appendingPathComponent(range), options: .atomic)
    }
    public func pendingUploads(deviceID: String, name: String, uploaded: [String: Date]) -> [(key: String, modified: Date, input: ScreenUpload)] {
        activity.days().compactMap { day in
            guard uploaded[day.key].map({ $0 < day.modified }) ?? true else { return nil }
            return (day.key, day.modified, ScreenUpload(deviceId: deviceID, deviceName: name, date: day.date, spans: activity.spans(on: day.date)))
        }
    }
    public func saveUploads(_ uploaded: [String: Date]) throws {
        try JSONEncoder().encode(uploaded).write(to: directory.appendingPathComponent("screen-uploads.json"), options: .atomic)
    }
}
