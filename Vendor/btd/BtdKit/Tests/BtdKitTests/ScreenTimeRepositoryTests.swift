import Foundation
import Testing
@testable import BtdKit

@Suite struct ScreenTimeRepositoryTests {
    @Test func localRecordingsBeatStaleServerAndInvalidateAfterCheckpoint() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let activity = ActivityStore(directory: folder.appendingPathComponent("ScreenTime"))
        let repository = ScreenTimeRepository(directory: folder)
        let date = Calendar.current.startOfDay(for: .now)
        var span = ActivitySpan(start: date, end: date.addingTimeInterval(60), bundleID: "com.apple.dt.Xcode", appName: "Xcode")
        try activity.setCurrent(span)
        #expect(await repository.day(date).summary?.total == 60)
        let empty = ScreenDay.local(date: date, spans: [])
        try await repository.save(day: empty, overview: ScreenOverview(days: []), from: date, to: date)
        #expect(await repository.day(date).summary?.total == 60)
        span.end = date.addingTimeInterval(90)
        try activity.setCurrent(span)
        let updated = await repository.snapshot(date: date, days: 7)
        #expect(updated.day.summary?.total == 90)
        #expect(updated.overview.days.last?.summary.total == 90)
        #expect(updated.overview.days.count == 7)
    }
    @Test func cachedDaySurvivesRestartAndUploadIncludesOnlyChangedDays() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let activity = ActivityStore(directory: folder.appendingPathComponent("ScreenTime"))
        let repository = ScreenTimeRepository(directory: folder)
        let date = Calendar.current.startOfDay(for: .now)
        let span = ActivitySpan(start: date, end: date.addingTimeInterval(120), bundleID: "synthetic.editor", appName: "Synthetic Editor")
        let remote = ScreenDay.local(date: date, spans: [span])
        try await repository.save(day: remote, overview: ScreenOverview(days: []), from: date, to: date)
        let reopened = ScreenTimeRepository(directory: folder)
        #expect(await reopened.day(date).summary?.total == 120)
        try activity.append(span)
        let uploads = await repository.pendingUploads(deviceID: "synthetic", name: "Test Mac", uploaded: [:])
        #expect(uploads.count == 1)
        let item = try #require(uploads.first)
        #expect(item.input.spans.count == 1)
        #expect(await repository.pendingUploads(deviceID: "synthetic", name: "Test Mac", uploaded: [item.key: item.modified]).isEmpty)
    }
}
