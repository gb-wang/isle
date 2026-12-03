import Foundation
import Testing
@testable import BtdKit

/// A synthetic Plane behind the btd server: it answers reads, applies writes and can fail.
@MainActor private final class FakePlane: PlaneTransport {
    var feed = PlaneFeed(connected: true, syncedAt: Date(timeIntervalSince1970: 1_800_000_000), projects: [PlaneProject(id: "p1", identifier: "SYN", name: "Synthetic")])
    var ranged: [PlaneItem] = []
    var failure: (any Error)?
    var writes: [[String: JSONValue]] = []
    var ranges: [String] = []
    static let todo = PlaneState(id: "s1", name: "Todo", group: .unstarted), done = PlaneState(id: "s2", name: "Done", group: .completed)
    func planeItems() async throws -> PlaneFeed { if let failure { throw failure }; return feed }
    func planeItems(from: String, to: String) async throws -> PlaneFeed {
        ranges.append(from + "|" + to)
        if let failure { throw failure }
        var value = feed; value.items = ranged; return value
    }
    func createPlaneItem(projectId: String, title: String, due: String?, priority: PlanePriority?) async throws -> PlaneItem {
        if let failure { throw failure }
        writes.append(["title": .string(title)])
        let item = PlaneItem(id: "new-\(writes.count)", projectId: projectId, identifier: "SYN-\(writes.count + 10)", title: title, state: Self.todo, priority: priority ?? .none, due: due)
        feed.items.append(item); return item
    }
    func updatePlaneItem(id: String, _ patch: PlaneItemPatch) async throws -> PlaneItem {
        if let failure { throw failure }
        writes.append(patch.body(id: id))
        guard let index = feed.items.firstIndex(where: { $0.id == id }) else { throw BtdError.server(404) }
        if let title = patch.title { feed.items[index].title = title }
        if let due = patch.due { feed.items[index].due = due }
        if let done = patch.done {
            feed.items[index].state = done ? Self.done : Self.todo
            feed.items[index].completedAt = done ? Date(timeIntervalSince1970: 1_800_003_600) : nil
        }
        return feed.items[index]
    }
}

@MainActor struct PlaneTests {
    private var calendar: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "America/New_York")!; return c }
    private let now = Date(timeIntervalSince1970: 1_794_240_000) // 2026-11-09 12:00 in New York
    private func item(_ key: String, due: String? = nil, group: PlaneGroup = .unstarted, priority: PlanePriority = .none, completedAt: Date? = nil) -> PlaneItem {
        PlaneItem(id: key, projectId: "p1", identifier: key, title: "Synthetic " + key, state: PlaneState(id: group.rawValue, name: group.rawValue, group: group),
                  priority: priority, due: due, completedAt: completedAt, link: "https://plane.example.test/synthetic/browse/\(key)/")
    }
    private func folder() -> URL { FileManager.default.temporaryDirectory.appendingPathComponent("btd-plane-\(UUID().uuidString)") }

    @Test func wireShapeDecodesAndUnknownValuesStayOpen() throws {
        let json = ##"{"connected":true,"syncedAt":"2026-11-09T12:00:00.000Z","error":null,"user":{"id":"u","name":"Synthetic Owner"},"projects":[{"id":"p1","identifier":"SYN","name":"Synthetic","enabled":true,"states":[{"id":"s1","name":"Todo","group":"unstarted","color":"#333333","isDefault":true,"sequence":20}]}],"items":[{"id":"i1","projectId":"p1","identifier":"SYN-1","title":"Synthetic item","state":{"id":"s9","name":"Review","group":"a-group-from-the-future","color":"#abcdef"},"priority":"critical","start":null,"due":"2026-11-10","completedAt":null,"updatedAt":"2026-11-08T10:00:00.000Z","assigneeIds":[],"parentId":null,"link":"https://plane.example.test/synthetic/browse/SYN-1/"}]}"##
        let feed = try BtdJSON.decoder().decode(PlaneFeed.self, from: Data(json.utf8))
        let first = try #require(feed.items.first)
        #expect(first.isOpen && first.state?.group == .unstarted && first.priority == PlanePriority.none && first.stage == .todo)
        #expect(first.url?.host == "plane.example.test")
        #expect(feed.projects.first?.states.first?.isDefault == true && feed.user?.name == "Synthetic Owner")
        // Only web links open; anything else in the field is not a URL to follow.
        var odd = first; odd.link = "javascript:alert(1)"; #expect(odd.url == nil)
        odd.link = "file:///etc/passwd"; #expect(odd.url == nil)
    }

    @Test func urgencyRingAndBarsFollowPlane() {
        let dues: [(String?, Int)] = [("2026-11-08", 3), ("2026-11-09", 2), ("2026-11-10", 1), ("2026-11-11", 1), ("2026-11-12", 0), (nil, 0)]
        for (due, expected) in dues { #expect(item("A", due: due).urgency(now: now, calendar: calendar) == expected) }
        #expect(item("A", due: "2026-11-01", group: .completed).urgency(now: now, calendar: calendar) == 0)
        #expect(PlaneGroup.allCases.map { BtdStage($0) } == [.backlog, .todo, .doing, .done, .done, .backlog])
        #expect(PlaneGroup.allCases.map(\.isOpen) == [true, true, true, false, false, true])
        #expect(PlanePriority.allCases.map(\.bars) == [3, 2, 1, 0, 0])
        // Finished late at night belongs to that local day, not the UTC one; cancelled is not "finished".
        let late = BtdJSON.date("2026-11-10T03:30:00.000Z")
        #expect(item("A", group: .completed, completedAt: late).finishedDay(calendar: calendar) == "2026-11-09")
        #expect(item("A", group: .cancelled, completedAt: late).finishedDay(calendar: calendar) == nil)
    }

    @Test func agendaGroupsAndOrdersOpenItems() {
        let items = [item("SYN-10"), item("SYN-9"), item("SYN-3", priority: .low), item("SYN-4", priority: .urgent), item("SYN-5", due: "2026-11-20"),
                     item("SYN-6", due: "2026-11-09"), item("SYN-7", due: "2026-11-01", priority: .low), item("SYN-8", due: "2026-11-02", priority: .high),
                     item("SYN-11", due: "2026-11-01", group: .completed), item("SYN-12", group: .cancelled)]
        let groups = PlaneAgenda.groups(items, now: now, calendar: calendar)
        #expect(groups[.overdue]?.map(\.identifier) == ["SYN-8", "SYN-7"])
        #expect(groups[.today]?.map(\.identifier) == ["SYN-6"])
        #expect(groups[.upcoming]?.map(\.identifier) == ["SYN-5"])
        #expect(groups[.undated]?.map(\.identifier) == ["SYN-4", "SYN-3", "SYN-9", "SYN-10"])
        #expect(PlaneAgenda.groups([], now: now, calendar: calendar).values.allSatisfy { $0.isEmpty })
    }

    @Test func refreshShowsTheServerThenKeepsTheLastCopyOffline() async throws {
        let server = FakePlane(), directory = folder()
        defer { try? FileManager.default.removeItem(at: directory) }
        server.feed.items = [item("SYN-1", due: "2026-11-09"), item("SYN-2", group: .completed)]
        let model = PlaneModel(transport: server, directory: directory)
        #expect(!model.loaded)
        await model.refresh()
        // Only open items are listed, whatever the server sends.
        #expect(model.loaded && model.connected && model.items.map(\.identifier) == ["SYN-1"] && model.error == nil)
        #expect(model.project("p1")?.name == "Synthetic" && model.due(onDay: "2026-11-09").count == 1)
        // The cache is written off the main actor; wait for it.
        for _ in 0..<100 where !FileManager.default.fileExists(atPath: directory.appendingPathComponent("plane.json").path) { try await Task.sleep(for: .milliseconds(20)) }
        server.failure = URLError(.notConnectedToInternet)
        let offline = PlaneModel(transport: server, directory: directory)
        await offline.refresh()
        #expect(offline.items.map(\.identifier) == ["SYN-1"] && offline.connected && offline.error == "Offline: showing the last copy")
        // Signing in again is said plainly, not called offline.
        server.failure = BtdError.unauthorized
        await offline.refresh()
        #expect(offline.error == BtdError.unauthorized.localizedDescription && offline.items.count == 1)
        // A disconnected Plane is not an error; it is simply empty.
        server.failure = nil; server.feed = PlaneFeed(connected: false, error: "stale")
        await offline.refresh()
        #expect(!offline.connected && offline.items.isEmpty && offline.error == nil)
    }

    @Test func writesGoThroughAndReplaceTheItem() async throws {
        let server = FakePlane()
        server.feed.items = [item("SYN-1")]
        let model = PlaneModel(transport: server, directory: nil)
        await model.refresh()
        let created = try #require(await model.create(projectId: "p1", title: "  Synthetic errand  ", due: "2026-11-11", priority: .high))
        #expect(created.title == "Synthetic errand" && model.items.count == 2)
        let first = try #require(model.item("SYN-1"))
        #expect(await model.update(first, PlaneItemPatch(due: .some("2026-11-12")))?.due == "2026-11-12")
        #expect(server.writes.last == ["id": .string("SYN-1"), "due": .string("2026-11-12")])
        #expect(await model.update(first, PlaneItemPatch(due: .some(nil)))?.due == nil)
        #expect(server.writes.last == ["id": .string("SYN-1"), "due": .null])
        // The ring: done leaves the open list but stays known for the day it was finished; again reopens.
        let finished = try #require(await model.toggle(first))
        #expect(!finished.isOpen && model.items.map(\.id) == [created.id])
        #expect(server.writes.last == ["id": .string("SYN-1"), "done": .bool(true)])
        let day = try #require(finished.finishedDay())
        #expect(model.finished(onDay: day).map(\.id) == ["SYN-1"])
        #expect(await model.toggle(finished)?.isOpen == true)
        #expect(Set(model.items.map(\.id)) == ["SYN-1", created.id] && model.finished(onDay: day).isEmpty)
    }

    @Test func refusedAndInvalidWritesChangeNothingAndSayWhy() async {
        let server = FakePlane()
        server.feed.items = [item("SYN-1")]
        let model = PlaneModel(transport: server, directory: nil)
        await model.refresh()
        let invalid: [(String, String?)] = [("", nil), ("   ", nil), ("two\nlines", nil), (String(repeating: "x", count: 256), nil), ("Synthetic", "2026-02-30"), ("Synthetic", "tomorrow")]
        for (title, due) in invalid {
            #expect(await model.create(projectId: "p1", title: title, due: due) == nil)
            #expect(model.error == BtdError.invalidTask.localizedDescription)
        }
        #expect(server.writes.isEmpty)
        let cases: [(any Error, String)] = [
            (URLError(.timedOut), "The change needs a connection to the server. Nothing was changed."),
            (BtdError.server(404), "That work item or project no longer exists. Refresh and try again."),
            (BtdError.server(409), "That project or work item is archived, or the change conflicts with it. Nothing was changed."),
            (BtdError.server(502), "The server did not accept the change. Nothing was changed."),
            (BtdError.forbidden, BtdError.forbidden.localizedDescription),
        ]
        for (failure, message) in cases {
            server.failure = failure
            #expect(await model.toggle(model.items[0]) == nil)
            #expect(model.error == message && model.items.map(\.id) == ["SYN-1"] && model.items[0].isOpen)
        }
        server.failure = nil
        #expect(await model.toggle(model.items[0]) != nil && model.error == nil)
    }

    @Test func theCalendarRangeIsKeptAcrossRefreshes() async throws {
        let server = FakePlane()
        let done = item("SYN-2", group: .completed, completedAt: BtdJSON.date("2026-11-05T15:00:00.000Z"))
        server.feed.items = [item("SYN-1", due: "2026-11-09")]; server.ranged = [done, item("SYN-1", due: "2026-11-09")]
        let model = PlaneModel(transport: server, directory: nil)
        let from = try #require(DayKey.date(from: "2026-11-01", calendar: calendar)), to = try #require(DayKey.date(from: "2026-11-30", calendar: calendar))
        await model.load(from: from, to: to, calendar: calendar)
        #expect(server.ranges == ["2026-11-01|2026-11-30"])
        #expect(model.finished(onDay: "2026-11-05", calendar: calendar).map(\.identifier) == ["SYN-2"])
        #expect(model.item("SYN-2")?.isOpen == false)
        await model.refresh()
        #expect(server.ranges.count == 2 && model.finished(onDay: "2026-11-05", calendar: calendar).count == 1)
        // The preview model needs no server.
        let preview = PlaneModel(preview: [done, item("SYN-3")], projects: [])
        #expect(preview.items.map(\.identifier) == ["SYN-3"] && preview.finished(onDay: "2026-11-05", calendar: calendar).count == 1)
        #expect(await preview.toggle(preview.items[0]) == nil)
    }

    @Test func dayKeysValidateAndLabel() {
        #expect(DayKey.valid("2026-11-09") && DayKey.valid("2028-02-29"))
        for bad in ["2026-02-30", "2026-13-01", "2026-1-01", "20261109", "tomorrow", "", "2026-11-09 "] { #expect(!DayKey.valid(bad)) }
        #expect(DayKey.label("2026-11-09", now: now, calendar: calendar) == "Today")
        #expect(DayKey.label("2026-11-10", now: now, calendar: calendar) == "Tomorrow")
        #expect(DayKey.label("2026-11-08", now: now, calendar: calendar) == "Yesterday")
        #expect(DayKey.label("not-a-day", now: now, calendar: calendar) == "not-a-day")
    }
}
