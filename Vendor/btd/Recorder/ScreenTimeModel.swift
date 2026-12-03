import SwiftUI
import AppKit
import BtdKit

@Observable @MainActor final class ScreenTimeModel {
    var day: ScreenDay?
    var today: ScreenDay?
    var overview: ScreenOverview?
    var loading = false
    var error: String?
    var enabled: Bool
    var settings: TrackerSettings
    var todaySeconds: Double = 0
    var lastUpload: Date?
    let permissions: RecorderPermissions
    @ObservationIgnored private let repository: ScreenTimeRepository
    @ObservationIgnored private let tracker: FocusTracker
    @ObservationIgnored private let api: BtdAPIClient?
    @ObservationIgnored private let directory: URL
    @ObservationIgnored private let preferences: UserDefaults
    @ObservationIgnored private let deviceId: String
    @ObservationIgnored private var runner: Task<Void, Never>?
    @ObservationIgnored private var uploaded: [String: Date] = [:]
    @ObservationIgnored private var recordingStarted = false
    @ObservationIgnored private var loadGeneration = 0
    @ObservationIgnored private var totalTask: Task<Void, Never>?
    @ObservationIgnored private var lastLocalRefresh = Date.distantPast
    @ObservationIgnored private var fetched: [String: Date] = [:]
    @ObservationIgnored private var selectedDate: Date?
    @ObservationIgnored private var selectedDays = 1
    @ObservationIgnored private var uploading = false
    @ObservationIgnored private var lastIconRefresh = Date.distantPast
    @ObservationIgnored private var activationObserver: NSObjectProtocol?
    let demo: Bool

    init(directory: URL, api: BtdAPIClient?, demo: Bool, preferencesOverride: UserDefaults? = nil) {
        self.directory = directory; self.api = api; self.demo = demo
        preferences = preferencesOverride ?? UserDefaults(suiteName: demo ? "me.gbwang.btd.demo.recorder" : "me.gbwang.btd.recorder")!
        repository = ScreenTimeRepository(directory: directory)
        tracker = FocusTracker(store: ActivityStore(directory: directory.appendingPathComponent("ScreenTime")))
        let tracker = self.tracker
        permissions = RecorderPermissions(checkAccessibility: { tracker.accessibility })
        enabled = !demo && preferences.bool(forKey: "enabled")
        settings = preferences.data(forKey: "settings").flatMap { try? JSONDecoder().decode(TrackerSettings.self, from: $0) } ?? TrackerSettings()
        deviceId = preferences.string(forKey: "deviceId") ?? UUID().uuidString.lowercased()
        if !demo { preferences.set(deviceId, forKey: "deviceId") }
        #if DEBUG
        if demo { today = ScreenTimePreview.day(.now); todaySeconds = today?.summary?.total ?? 0 }
        #endif
        uploaded = demo ? [:] : (try? JSONDecoder().decode([String: Date].self, from: Data(contentsOf: directory.appendingPathComponent("screen-uploads.json")))) ?? [:]
    }
    func start() {
        guard runner == nil, !demo else { return }
        configure()
        updateTotal()
        activationObserver = NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshPermissions() }
        }
        runner = Task { [weak self] in
            while !Task.isCancelled {
                self?.refreshPermissions(retryBrowserAccess: false)
                await self?.upload()
                do { try await Task.sleep(for: .seconds(60)) } catch { return }
            }
        }
    }
    func stop() {
        loadGeneration += 1; totalTask?.cancel(); totalTask = nil; runner?.cancel(); runner = nil; tracker.stop(); recordingStarted = false
        if let activationObserver { NotificationCenter.default.removeObserver(activationObserver) }
        activationObserver = nil
    }
    func refreshPermissions(retryBrowserAccess: Bool = true) {
        if retryBrowserAccess { tracker.refreshBrowserPermissions() }
        permissions.refresh(deniedBrowsers: tracker.automationDenied)
    }
    func configure() {
        guard !demo else { return }
        preferences.set(enabled, forKey: "enabled")
        preferences.set(try? JSONEncoder().encode(settings), forKey: "settings")
        tracker.configure(settings)
        if enabled && !recordingStarted { tracker.start(); recordingStarted = true }
        tracker.paused = !enabled
        refreshPermissions(retryBrowserAccess: false)
    }
    var permissionNote: String? {
        if settings.recordTitles == true && !permissions.accessibilityGranted { return "Accessibility is unavailable to this app build. Refresh permissions after returning from System Settings." }
        if !permissions.deniedBrowsers.isEmpty { return "Website access was denied by: " + permissions.deniedBrowsers.joined(separator: ", ") }
        return nil
    }
    func updateTotal() {
        guard !demo, totalTask == nil, Date.now.timeIntervalSince(lastLocalRefresh) >= 15 else { return }
        lastLocalRefresh = .now
        let generation = loadGeneration
        totalTask = Task { [weak self, repository] in
            let value = await repository.day(.now)
            guard !Task.isCancelled, let self else { return }
            self.today = value; self.todaySeconds = value.summary?.total ?? 0
            if generation == self.loadGeneration, let date = self.selectedDate, Calendar.current.isDateInToday(date) {
                self.day = value
                if let summary = value.summary {
                    self.overview?.days.removeAll { $0.date == value.date }
                    self.overview?.days.append(.init(date: value.date, summary: summary))
                    self.overview?.days.sort { $0.date < $1.date }
                }
            }
            self.totalTask = nil
        }
    }
    func upload() async {
        guard !demo, let api, !uploading else { return }
        uploading = true
        defer { uploading = false }
        updateTotal()
        do {
            let pending = await repository.pendingUploads(deviceID: deviceId, name: Host.current().localizedName ?? "Mac", uploaded: uploaded)
            for day in pending {
                try Task.checkCancellation()
                try await api.uploadScreenTime(day.input)
                try Task.checkCancellation()
                uploaded[day.key] = day.modified; lastUpload = .now
                try await repository.saveUploads(uploaded)
            }
            if Date.now.timeIntervalSince(lastIconRefresh) >= 3600 {
                let known = try await api.knownScreenIcons()
                let snapshot = await repository.day(.now)
                var icons: [String: String] = [:]
                for bundle in Set(snapshot.spans.map(\.bundleId)).subtracting(known) {
                    try Task.checkCancellation()
                    if let png = await Self.icon(bundle) { icons[bundle] = png }
                }
                if !icons.isEmpty { try await api.uploadScreenIcons(icons) }
                lastIconRefresh = .now
            }
            error = nil
        } catch is CancellationError {} catch { self.error = error.localizedDescription }
    }
    @concurrent nonisolated private static func icon(_ bundle: String) async -> String? {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle),
              let tiff = NSWorkspace.shared.icon(forFile: url.path).tiffRepresentation,
              let bitmap = NSBitmapImageRep(data: tiff), let png = bitmap.representation(using: .png, properties: [:]), png.count <= 256 * 1024 else { return nil }
        return png.base64EncodedString()
    }
    /// The server's report for a day, or the same report computed here when offline.
    func report(date: Date, day: ScreenDay, tasksDone: Int) async -> ScreenReportResponse {
        if let api, !demo {
            if let response = try? await api.screenTimeReport(DayKey.string(for: date)) { return response }
        }
        let local = ScreenDayReport(day: day, history: await history(before: date), tasksDone: tasksDone)
        return ScreenReportResponse(report: local, status: "off", error: api == nil || demo ? nil : "Offline: computed on this Mac")
    }
    func rewriteReport(date: Date) async throws -> ScreenReportResponse {
        guard let api else { throw BtdError.invalidTask }
        return try await api.rewriteScreenTimeReport(DayKey.string(for: date))
    }
    /// Earlier cached days, for the day report's "your usual".
    func history(before date: Date, days: Int = 14) async -> [Double] {
        guard let previous = Calendar.current.date(byAdding: .day, value: -1, to: date) else { return [] }
        #if DEBUG
        if demo {
            return (0..<days).compactMap { offset in Calendar.current.date(byAdding: .day, value: -offset, to: previous).flatMap { ScreenTimePreview.day($0).summary?.total } }
        }
        #endif
        return await repository.snapshot(date: previous, days: days).overview.days.map(\.summary.total)
    }
    func load(date: Date, days: Int) async {
        #if DEBUG
        if demo {
            day = ScreenTimePreview.day(date)
            overview = ScreenOverview(days: (0..<days).compactMap { offset in
                guard let value = Calendar.current.date(byAdding: .day, value: -offset, to: date), let summary = ScreenTimePreview.day(value).summary else { return nil }
                return ScreenOverview.Day(date: DayKey.string(for: value), summary: summary)
            }.reversed())
            error = nil
            return
        }
        #endif
        loadGeneration += 1; let generation = loadGeneration
        selectedDate = date; selectedDays = days
        loading = true
        defer { if generation == loadGeneration { loading = false } }
        let local = await repository.snapshot(date: date, days: days)
        guard !Task.isCancelled, generation == loadGeneration else { return }
        day = local.day; overview = local.overview
        if Calendar.current.isDateInToday(date) { today = local.day; todaySeconds = local.day.summary?.total ?? 0 }
        let key = "\(DayKey.string(for: date))|\(days)"
        guard let api, Date.now.timeIntervalSince(fetched[key] ?? .distantPast) >= 60 else { return }
        let from = Calendar.current.date(byAdding: .day, value: -(days - 1), to: date) ?? date
        do {
            async let remoteDay = api.screenTimeDay(DayKey.string(for: date))
            async let remoteRange = api.screenTimeOverview(from: DayKey.string(for: from), to: DayKey.string(for: date))
            let (value, range) = try await (remoteDay, remoteRange)
            try Task.checkCancellation()
            try await repository.save(day: value, overview: range, from: from, to: date)
            let refreshed = await repository.snapshot(date: date, days: days)
            guard !Task.isCancelled, generation == loadGeneration else { return }
            fetched[key] = .now
            day = refreshed.day; overview = refreshed.overview; error = nil
            if Calendar.current.isDateInToday(date) { today = refreshed.day; todaySeconds = refreshed.day.summary?.total ?? 0 }
        } catch is CancellationError {} catch {
            guard !Task.isCancelled, generation == loadGeneration else { return }
            self.error = "Offline view: " + error.localizedDescription
        }
    }
}
