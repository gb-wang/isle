import Foundation
import Observation

/// Read-only companion for devices that display the Mac's recordings.
@Observable @MainActor public final class ScreenTimeReader {
    public private(set) var day: ScreenDay?
    public private(set) var overview: ScreenOverview?
    public private(set) var loading = false
    public private(set) var error: String?
    @ObservationIgnored private let repository: ScreenTimeRepository
    @ObservationIgnored private var generation = 0
    public init(directory: URL) { repository = ScreenTimeRepository(directory: directory) }
    public func load(api: BtdAPIClient?, date: Date, days: Int) async {
        generation += 1; let request = generation
        loading = true; defer { if generation == request { loading = false } }
        let cached = await repository.snapshot(date: date, days: days)
        guard !Task.isCancelled, request == generation else { return }
        day = cached.day; overview = cached.overview
        guard let api else { return }
        let from = Calendar.current.date(byAdding: .day, value: -(days - 1), to: date) ?? date
        do {
            async let selected = api.screenTimeDay(DayKey.string(for: date))
            async let range = api.screenTimeOverview(from: DayKey.string(for: from), to: DayKey.string(for: date))
            let (day, overview) = try await (selected, range)
            try Task.checkCancellation()
            try await repository.save(day: day, overview: overview, from: from, to: date)
            guard request == generation else { return }
            self.day = day; self.overview = overview; error = nil
        } catch is CancellationError {} catch {
            if request == generation { self.error = "Offline view: " + error.localizedDescription }
        }
    }
    public func preview(day: ScreenDay, overview: ScreenOverview) { self.day = day; self.overview = overview }
}
