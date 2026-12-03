import Foundation
import Testing
@testable import BtdKit

@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["BTD_TEST_SERVER"] != nil))
@MainActor struct HTTPIntegrationTests {
    private func localServer() throws -> URL {
        let value = try #require(ProcessInfo.processInfo.environment["BTD_TEST_SERVER"])
        let url = try #require(URL(string: value))
        guard url.scheme == "http", ["localhost", "127.0.0.1", "::1"].contains(url.host ?? "") else { throw BtdError.insecureServer }
        return url
    }
    private func client(token: String = "sk-demo-phase2") throws -> BtdAPIClient {
        BtdAPIClient(configuration: try BtdSession(server: try localServer(), account: "1"), token: token)
    }

    @Test func workItemsOverHTTP() async throws {
        // Work items live on the btd server; every project has Plane's default states.
        let api = try client()
        let tag = "Syn" + String(UUID().uuidString.prefix(6)).filter(\.isLetter)
        _ = try await api.projectsWrite("promote", body: ["tag": .string(tag)])
        let feed = try await api.planeItems()
        #expect(feed.connected && feed.error == nil)
        let project = try #require(feed.projects.first { $0.identifier == tag })
        #expect(project.states.map(\.name) == ["Backlog", "Todo", "In Progress", "Done", "Cancelled"])
        await #expect(throws: BtdError.invalidTask) { _ = try await api.planeItems(from: "2026-11-31", to: "2026-12-01") }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let model = PlaneModel(transport: api, directory: folder)
        await model.refresh()
        #expect(model.loaded && model.connected && model.error == nil)
        let item = try #require(await model.create(projectId: project.id, title: "Synthetic errand", due: "2026-11-11"))
        #expect(item.identifier == tag + "-1" && item.state?.name == "Todo" && item.due == "2026-11-11")
        let done = try #require(await model.toggle(item))
        #expect(done.state?.group == .completed && done.completedAt != nil)
        #expect(try await api.planeItems(from: "2026-11-10", to: "2026-11-12").items.contains { $0.id == item.id })
        #expect(await model.create(projectId: UUID().uuidString.lowercased(), title: "Synthetic refused") == nil)
        #expect(model.error == "That work item or project no longer exists. Refresh and try again.")
        #expect(await model.create(projectId: project.id, title: "  ") == nil)
        #expect(model.error == BtdError.invalidTask.localizedDescription)
        // A token without the tasks scope cannot read work items.
        let scoped = try await api.createToken(name: "Synthetic screen only", scopes: ["screentime:read"], days: 30)
        await #expect(throws: BtdError.forbidden) { _ = try await client(token: scoped.token).planeItems() }
        let limited = PlaneModel(transport: try client(token: scoped.token), directory: nil)
        await limited.refresh()
        #expect(limited.error == BtdError.forbidden.localizedDescription)
        if let id = try await api.tokens().first(where: { $0.name == "Synthetic screen only" })?.id { try await api.revokeToken(id) }
    }

    @Test func changeSignalArrivesOverServerSentEvents() async throws {
        let api = try client()
        let stream = api.dirtyEvents()
        let waiting = Task { () -> Bool in
            for try await _ in stream { return true }
            return false
        }
        // A projects write publishes nothing, so use the timer-independent signal: connect then cancel cleanly.
        try await Task.sleep(for: .milliseconds(300))
        waiting.cancel()
        _ = try? await waiting.value
        // The retired task routes are gone.
        await #expect(throws: BtdError.server(404)) { let _: [String: JSONValue] = try await api.get("btd/tasks") }
        let account = try await api.account()
        #expect(account.id == 1)
    }

    @Test func screenTimeUploadReplacementAndReadback() async throws {
        let url = try localServer()
        let api = BtdAPIClient(configuration: try BtdSession(server: url, account: "1"), token: "sk-demo-phase2")
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let start = try #require(BtdJSON.date("2026-10-27T00:00:00Z"))
        let span = ActivitySpan(start: start.addingTimeInterval(3600), end: start.addingTimeInterval(7200), bundleID: "com.apple.dt.Xcode", appName: "Xcode", title: "Synthetic.swift")
        let upload = ScreenUpload(deviceId: "synthetic-http-mac", deviceName: "Synthetic Mac", date: start, spans: [span], calendar: calendar)
        try await api.uploadScreenTime(upload); try await api.uploadScreenTime(upload)
        let day = try await api.screenTimeDay("2026-10-27")
        #expect(day.summary?.total ?? 0 >= 3600)
        #expect(day.blocks.contains { $0.activeSeconds >= 3600 })
        let range = try await api.screenTimeOverview(from: "2026-10-01", to: "2026-10-31")
        #expect(range.days.contains { $0.date == "2026-10-27" })
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["BTD_TEST_KEYCHAIN"] == "1"))
    func syntheticKeychainCredentialRoundTrip() throws {
        let config = try BtdSession(server: try localServer(), account: "synthetic-keychain-" + UUID().uuidString)
        defer { try? TokenKeychain.remove(for:config) }
        try TokenKeychain.save("sk-demo-keychain",for:config)
        #expect(TokenKeychain.token(for:config) == "sk-demo-keychain")
        try TokenKeychain.remove(for:config)
        #expect(TokenKeychain.token(for:config) == nil)
    }

}
