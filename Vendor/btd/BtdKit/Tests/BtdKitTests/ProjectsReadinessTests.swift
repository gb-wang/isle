import Foundation
import Testing
@testable import BtdKit

/// The recorder-to-attribution data path, the shared day lens and free-time logging.
/// Synthetic spans, tasks and sessions only.
@MainActor struct ProjectsReadinessTests {
    private func at(_ seconds: Double) -> Date { Date(timeIntervalSince1970: seconds) }
    private var utc: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; return c }

    // MARK: recorder signals

    @Test func storedSpansWithoutTheNewFieldsStillDecode() throws {
        let line = #"{"appName":"Xcode","bundleID":"com.apple.dt.Xcode","end":120,"start":60,"title":"Synthetic.swift"}"#
        let span = try ActivityStore.decoder.decode(ActivitySpan.self, from: Data(line.utf8))
        #expect(span.page == nil && span.repo == nil && span.idle == nil && !span.isIdle)
        var other = span
        #expect(span.continues(other))
        other.page = "github.com/jhu-ip/hw3"
        #expect(!span.continues(other))
        other = span; other.idle = true
        #expect(!span.continues(other))
        other = span; other.idle = false
        #expect(span.continues(other))
        let encoded = String(decoding: try ActivityStore.encoder.encode(span), as: UTF8.self)
        #expect(!encoded.contains("page") && !encoded.contains("idle"))
    }

    @Test func locationsAreCleanedLikeTheServer() {
        // The same cases as server/src/screenTime.test.ts.
        #expect(ScreenLocation.clean("https://user:secret@github.com/JHU-IP/hw3.git?tab=1#x") == "github.com/JHU-IP/hw3")
        #expect(ScreenLocation.clean("git@github.com:jhu-ip/hw3.git") == "github.com/jhu-ip/hw3")
        #expect(ScreenLocation.clean("localhost:8080/app?token=1") == "localhost:8080/app")
        #expect(ScreenLocation.clean("webwork.jhu.edu/calc3/hw/") == "webwork.jhu.edu/calc3/hw")
    }

    @Test func uploadsKeepIdleApartAndActivityWins() throws {
        let day = utc.startOfDay(for: at(1_793_664_000))
        let base = day.timeIntervalSince1970
        let spans = [
            ActivitySpan(start: at(base + 3600), end: at(base + 7200), bundleID: "com.apple.Safari", appName: "Safari", domain: "github.com", page: "github.com/jhu-ip/hw3"),
            // Overlaps the active span by ten minutes: only the rest is idle.
            ActivitySpan(start: at(base + 6600), end: at(base + 9000), bundleID: "com.apple.Preview", appName: "Preview", title: "Problem Set 7.pdf", idle: true),
        ]
        let upload = ScreenUpload(deviceId: "synthetic", deviceName: "Synthetic Mac", date: day, spans: spans, calendar: utc)
        #expect(upload.spans.count == 1 && upload.spans[0].page == "github.com/jhu-ip/hw3" && upload.spans[0].idle == nil)
        let idle = try #require(upload.idle)
        #expect(idle.count == 1 && idle[0].start == base + 7200 && idle[0].end == base + 9000 && idle[0].idle == true)
        let body = try JSONValue.object(upload)
        #expect(body["idle"] != nil)
        let quiet = ScreenUpload(deviceId: "synthetic", deviceName: "Synthetic Mac", date: day, spans: [spans[0]], calendar: utc)
        #expect(try JSONValue.object(quiet)["idle"] == nil)

        let local = ScreenDay.local(date: day, spans: spans, calendar: utc)
        #expect(local.summary?.total == 3600)
        #expect(local.spans.count == 1 && local.idle?.count == 1)
        #expect(local.attributableSpans.map { $0.idle == true } == [false, true])
    }

    @Test func idleStretchesCountOnlyWhenKept() async {
        let model = ProjectsModel(synthetic: ProjectsState(projects: [BtdProject(tag: "calc", color: "#4F6BED")],
            rules: [ProjectRule(id: "r", kind: .title, pattern: "problem set", project: "calc", from: "2026-01-01", countsWhileIdle: true, createdAt: "2026-01-01T00:00:00.000Z")]))
        var kept = ScreenSpan(ActivitySpan(start: at(0), end: at(600), bundleID: "com.apple.Preview", appName: "Preview", title: "Problem Set 7.pdf"))
        var dropped = ScreenSpan(ActivitySpan(start: at(600), end: at(900), bundleID: "com.apple.mail", appName: "Mail"))
        kept.idle = true; dropped.idle = true
        let day = ScreenDay(date: "2026-11-02", dayStart: 0, dayEnd: 86400, timeZone: "UTC", summary: nil, spans: [], idle: [kept, dropped], blocks: [], insights: [])
        let result = model.attribute(day: day, sessions: [])
        #expect(result.projects.first?.seconds == 600)
        #expect(result.leftOut.idle == 300)
        #expect(result.pieces.map(\.span) == [0, 1])
    }

    // MARK: lens

    private func lens() -> ProjectDayLens {
        let state = ProjectsState(projects: [BtdProject(tag: "calc", color: "#4F6BED"), BtdProject(tag: "ip", color: "#2E9E6B")],
            rules: [ProjectRule(id: "web", kind: .site, pattern: "webwork.jhu.edu", project: "calc", from: "2026-01-01", createdAt: "2026-01-01T00:00:00.000Z")])
        func span(_ start: Double, _ end: Double, _ bundle: String, _ app: String, domain: String? = nil, title: String? = nil) -> ScreenSpan {
            ScreenSpan(ActivitySpan(start: at(start), end: at(end), bundleID: bundle, appName: app, title: title, domain: domain))
        }
        let spans = [span(0, 600, "com.apple.Safari", "Safari", domain: "webwork.jhu.edu", title: "WeBWorK"),
                     span(630, 900, "com.apple.Safari", "Safari", domain: "webwork.jhu.edu", title: "WeBWorK"),
                     span(900, 1500, "com.apple.Safari", "Safari", domain: "youtube.com", title: "video"),
                     span(1500, 1800, "com.apple.mail", "Mail", title: "Inbox")]
        let day = ScreenDay(date: "2026-11-02", dayStart: 0, dayEnd: 86400, timeZone: "UTC", summary: nil, spans: spans, blocks: [], insights: [])
        let session = ProjectTimerSession(id: "s", project: "ip", itemId: "item-3", title: "Homework 3", deviceId: "synthetic", startedAt: at(900), endedAt: at(2400), status: .stopped,
                                          lastHeartbeatAt: at(2400), segments: [ProjectTimerSegment(start: at(900), end: at(2400))], revision: 1)
        let model = ProjectsModel(synthetic: state)
        let attribution = model.attribute(day: day, sessions: [session])
        return ProjectDayLens(day: day, attribution: attribution, state: state, sessions: [session])
    }

    @Test func lensKeysTotalsAndReasons() {
        let lens = lens()
        // #ip: the timer over Mail and the untracked rest of its session; #calc: two WeBWorK spans.
        #expect(lens.totals.map(\.key) == ["ip", "calc", "unassigned.leisure"])
        #expect(lens.totals.map(\.seconds) == [900, 870, 600])
        #expect(lens.countedSeconds == 2370)
        #expect(lens.unassignedSeconds == 600)
        let reasons = lens.pieces.map(lens.reason)
        #expect(reasons.contains("Site webwork.jhu.edu → #calc"))
        #expect(reasons.contains("Leisure during the Homework 3 timer · left out"))
        #expect(reasons.contains("Timer · Homework 3"))
        #expect(lens.pieces.contains { lens.appName($0) == "Timer" && lens.windowTitle($0) == "Homework 3" })
        #expect(ProjectDayLens.category(of: "unassigned.leisure") == "leisure" && ProjectDayLens.category(of: "calc") == nil)
        #expect(ProjectDayLens.keyMatches("unassigned", "unassigned.code") && !ProjectDayLens.keyMatches("unassigned", "calc"))
        #expect(lens.pieces.filter { lens.matches("unassigned", $0) }.allSatisfy { $0.project == nil })
    }

    @Test func lensRunsJoinShortGapsAndGroupLists() {
        let lens = lens()
        // The two WeBWorK spans 30 seconds apart are one project run.
        let first = lens.projectRuns()[0]
        #expect(first.key.hasPrefix("calc|") && first.start == 0 && first.end == 900 && first.seconds == 870)
        #expect(lens.activityRuns().count == 4)
        #expect(ProjectDayLens.ranges(lens.pieces) == [ProjectRange(start: 0, end: 2400)])
        let apps = lens.grouped(lens.pieces, by: .apps)
        #expect(apps.map(\.label) == ["Safari", "Mail"])
        #expect(lens.grouped(lens.pieces, by: .sites).map(\.label) == ["webwork.jhu.edu", "youtube.com"])
        #expect(ProjectDayLens.split(apps[0].pieces, duration: { "\(Int($0))s" }) == "#calc 870s · Unassigned 600s")
    }

    // MARK: free time

    @Test func freeTimeSkipsTimedWorkAndTheFuture() {
        let running = ProjectTimerSession(id: "r", project: "ip", title: "Running", deviceId: "synthetic", startedAt: at(5000), status: .running,
                                          lastHeartbeatAt: at(5000), segments: [ProjectTimerSegment(start: at(5000), end: nil)], revision: 1)
        let stopped = ProjectTimerSession(id: "s", project: "ip", title: "Stopped", deviceId: "synthetic", startedAt: at(1000), endedAt: at(2000), status: .stopped,
                                          lastHeartbeatAt: at(2000), segments: [ProjectTimerSegment(start: at(1000), end: at(1500)), ProjectTimerSegment(start: at(1800), end: at(2000))], revision: 1)
        let free = ProjectFreeTime.segments(in: [ProjectRange(start: 0, end: 3000), ProjectRange(start: 2900, end: 7000)], taken: [running, stopped], now: at(6000))
        #expect(free.map { [$0.start.timeIntervalSince1970, $0.end!.timeIntervalSince1970] } == [[0, 1000], [1500, 1800], [2000, 3000], [3000, 5000]])
        #expect(ProjectFreeTime.segments(in: [ProjectRange(start: 1000, end: 1530)], taken: [stopped], now: at(6000)).isEmpty)
        #expect(ProjectFreeTime.segments(in: [ProjectRange(start: 7000, end: 8000)], taken: [], now: at(6000)).isEmpty)
    }

    // MARK: model

    @Test func periodsReloadAndSurviveARestart() async {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("btd-projects-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let server = FakeProjectsServer()
        server.state = ProjectsState(projects: [BtdProject(tag: "calc", color: "#4F6BED")])
        let model = ProjectsModel(directory: folder, transport: server)
        await model.refresh()
        #expect(await model.assign(start: 0, end: 600, project: "calc"))
        #expect(await model.assign(start: 900, end: 1200, project: nil))
        let removed = model.periods.values.first { $0.project == nil }!.id
        server.periods.removeAll { $0.id == removed } // removed on another device
        await model.loadPeriods(from: 0, to: 86400)
        #expect(model.periods.keys.sorted() == server.periods.map(\.id).sorted())
        let reopened = ProjectsModel(directory: folder, transport: nil)
        #expect(reopened.periods.count == 1 && !reopened.canEdit)
        #expect(await reopened.assign(start: 0, end: 60, project: "calc") == false)
        #expect(await reopened.deletePeriod(server.periods[0].id) == false)
        #expect(await model.deletePeriod(server.periods[0].id))
        #expect(model.periods.isEmpty && server.periods.isEmpty)
    }

    @Test func syntheticArchiveAndCopyFollowTheServerRules() async {
        let model = ProjectsModel(synthetic: ProjectsState(projects: [BtdProject(tag: "calc", color: "#4F6BED"), BtdProject(tag: "calc2", color: "#E0803A")]))
        #expect(await model.addRule(kind: .site, pattern: "webwork.jhu.edu", project: "calc", from: "2026-09-01"))
        #expect(await model.addRule(kind: .app, pattern: "Preview", project: "calc", from: "2026-12-01"))
        #expect(await model.copyRules(from: "calc", to: "calc2", start: "2027-01-20"))
        #expect(await model.copyRules(from: "calc", to: "calc2", start: "2027-01-20"))
        #expect(model.rules(for: "calc2").map(\.pattern).sorted() == ["Preview", "webwork.jhu.edu"])
        #expect(await model.archive("calc", on: "2026-11-15"))
        #expect(model.rules(for: "calc").map(\.pattern) == ["webwork.jhu.edu"])
        #expect(model.rules(for: "calc")[0].to == "2026-11-15")
        #expect(model.active.map(\.tag) == ["calc2"])
        #expect(await model.unarchive("calc"))
        #expect(model.active.count == 2)
    }
}
