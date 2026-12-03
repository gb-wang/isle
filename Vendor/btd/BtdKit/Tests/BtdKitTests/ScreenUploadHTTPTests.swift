import Foundation
import Testing
@testable import BtdKit

@Suite(.enabled(if: ProcessInfo.processInfo.environment["BTD_TEST_SERVER"] != nil))
struct ScreenUploadHTTPTests {
    @Test func overlappingCheckpointUploadsWithoutChangingRecordings() async throws {
        let url = try #require(URL(string: ProcessInfo.processInfo.environment["BTD_TEST_SERVER"] ?? ""))
        guard url.scheme == "http", ["localhost", "127.0.0.1", "::1"].contains(url.host ?? "") else { throw BtdError.insecureServer }
        let api = BtdAPIClient(configuration: try BtdSession(server: url, account: "1"), token: "sk-demo-phase2")
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = ActivityStore(directory: folder.appendingPathComponent("ScreenTime"))
        let date = Calendar.current.startOfDay(for: .now)
        let finished = ActivitySpan(start: date, end: date.addingTimeInterval(120), bundleID: "synthetic.editor", appName: "Editor", title: "Synthetic document", path: "/synthetic/document", domain: "example.test")
        var checkpoint = finished
        checkpoint.end = date.addingTimeInterval(180)
        try store.append(finished)
        try store.setCurrent(checkpoint)
        let originalLines = try Data(contentsOf: store.fileURL(for: date))
        let originalCheckpoint = try Data(contentsOf: store.currentURL)
        let repository = ScreenTimeRepository(directory: folder)
        let uploads = await repository.pendingUploads(deviceID: UUID().uuidString, name: "Synthetic Mac", uploaded: [:])
        let upload = try #require(uploads.first)
        var raw = upload.input; raw.spans = store.spans(on: date).map(ScreenSpan.init)
        do { try await api.uploadScreenTime(raw); Issue.record("The server accepted overlapping raw checkpoints") }
        catch { #expect(error as? BtdError == .server(400)) }
        #expect(await repository.day(date).summary?.total == 180)
        try await api.uploadScreenTime(upload.input)
        let day = try await api.screenTimeDay(upload.key)
        #expect(day.summary?.total == 180)
        #expect(day.spans.allSatisfy { $0.title == finished.title && $0.path == finished.path && $0.domain == finished.domain })
        // Whole-day replacement is safe to retry.
        try await api.uploadScreenTime(upload.input)
        #expect(try await api.screenTimeDay(upload.key).summary?.total == 180)
        #expect(try Data(contentsOf: store.fileURL(for: date)) == originalLines)
        #expect(try Data(contentsOf: store.currentURL) == originalCheckpoint)
        #expect(store.total(on: date) == 300)
    }
}
