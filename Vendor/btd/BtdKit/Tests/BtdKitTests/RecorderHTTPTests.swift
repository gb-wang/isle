import Foundation
import Testing
@testable import BtdKit

/// The recorder's whole contract with the server, over real HTTP (docs/adr/0004-stable-recorder.md).
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["BTD_TEST_SERVER"] != nil))
struct RecorderHTTPTests {
    private func server() throws -> URL {
        let url = try #require(URL(string: ProcessInfo.processInfo.environment["BTD_TEST_SERVER"] ?? ""))
        guard url.scheme == "http", ["localhost", "127.0.0.1", "::1"].contains(url.host ?? "") else { throw BtdError.insecureServer }
        return url
    }

    @Test func aRecorderTokenUploadsAndReadsSettingsButNothingElse() async throws {
        let url = try server()
        let owner = BtdAPIClient(configuration: try BtdSession(server: url, account: "1"), token: "sk-demo-phase2")
        let created = try await owner.createToken(name: "Synthetic recorder", scopes: ["recorder"], days: 30)
        let probe = BtdAPIClient(configuration: try BtdSession(server: url, account: "verifying"), token: created.token)
        let identity = try await probe.account()
        let recorder = BtdAPIClient(configuration: try BtdSession(server: url, account: String(identity.id)), token: created.token)

        let _: [String: JSONValue] = try await owner.post("screen-time/settings", body: ["recording": .bool(true), "matchGitRepos": .bool(true), "idleMinutes": .number(7)])
        let settings = try await recorder.recorderSettings()
        #expect(settings.recording == true)
        #expect(settings.applied(to: TrackerSettings()).matchGitRepos == true)
        #expect(settings.applied(to: TrackerSettings()).idleMinutes == 7)

        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = ActivityStore(directory: folder.appendingPathComponent("ScreenTime"))
        // Not today: ScreenUploadHTTPTests owns today's total for this synthetic account.
        let date = Calendar.current.startOfDay(for: .now.addingTimeInterval(-3 * 86400))
        try store.append(ActivitySpan(start: date, end: date.addingTimeInterval(90), bundleID: "synthetic.recorder", appName: "Synthetic", title: nil, path: nil, domain: nil))
        let upload = try #require(await ScreenTimeRepository(directory: folder).pendingUploads(deviceID: UUID().uuidString, name: "Synthetic Mac", uploaded: [:]).first)
        try await recorder.uploadScreenTime(upload.input)
        _ = try await recorder.knownScreenIcons()

        await #expect(throws: BtdError.forbidden) { _ = try await recorder.screenTimeDay(upload.key) }
        await #expect(throws: BtdError.forbidden) { _ = try await recorder.timerState() }
        await #expect(throws: BtdError.forbidden) { _ = try await recorder.tokens() }
        await #expect(throws: BtdError.forbidden) { _ = try await recorder.planeItems() }
        #expect(try await owner.screenTimeDay(upload.key).summary?.total ?? 0 >= 90)
    }
}
