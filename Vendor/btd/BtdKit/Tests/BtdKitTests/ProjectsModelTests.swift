import Foundation
import Testing
@testable import BtdKit

/// Synthetic accounts, tasks and recordings only.
@MainActor final class FakeProjectsServer: ProjectsTransport {
    var state = ProjectsState()
    var periods: [ManualPeriod] = []
    var offline = false
    var writes: [(String, [String: JSONValue])] = []
    func projects() async throws -> ProjectsState {
        if offline { throw URLError(.notConnectedToInternet) }
        return state
    }
    func projectsWrite(_ route: String, body: [String: JSONValue]) async throws -> ProjectsState {
        if offline { throw URLError(.notConnectedToInternet) }
        writes.append((route, body))
        if route == "promote", case .string(let tag) = body["tag"] { state.projects.append(BtdProject(tag: tag, color: "#4F6BED")) }
        if route == "rules/create", case .string(let id) = body["id"], case .string(let pattern) = body["pattern"], case .string(let project) = body["project"],
           case .string(let from) = body["from"] {
            state.rules.append(ProjectRule(id: id, kind: .app, pattern: pattern, project: project, from: from, createdAt: "2026-11-01T00:00:00.000Z"))
        }
        if route == "rules/update", case .string(let id) = body["id"], let index = state.rules.firstIndex(where: { $0.id == id }) {
            if case .string(let to) = body["to"] { state.rules[index].to = to } else { state.rules[index].to = nil }
        }
        if route == "demote" { throw BtdError.server(404) }
        return state
    }
    func projectPeriods(from: Double, to: Double) async throws -> [ManualPeriod] { periods.filter { $0.start < to && $0.end > from } }
    func createProjectPeriod(_ body: [String: JSONValue]) async throws -> ManualPeriod {
        guard case .string(let id) = body["id"], case .number(let start) = body["start"], case .number(let end) = body["end"] else { throw BtdError.invalidResponse }
        var project: String?
        if case .string(let value) = body["project"] { project = value }
        let period = ManualPeriod(id: id, start: start, end: end, project: project, createdAt: "2026-11-02T00:00:00.000Z")
        periods.append(period)
        return period
    }
    func deleteProjectPeriod(id: String) async throws { periods.removeAll { $0.id == id } }
    var totals: ProjectRangeTotals?
    var suggestions: [RuleSuggestion] = []
    var dismissed: [[String: JSONValue]] = []
    func projectTotals(from: String, to: String, timeZone: String) async throws -> ProjectRangeTotals {
        guard var totals else { throw BtdError.invalidResponse }
        totals.from = from; totals.to = to
        return totals
    }
    func projectSuggestions(today: String) async throws -> [RuleSuggestion] { suggestions }
    func dismissProjectSuggestion(_ body: [String: JSONValue]) async throws { dismissed.append(body) }
}

@MainActor struct ProjectsModelTests {
    private func directory() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("btd-projects-\(UUID().uuidString)")
    }
    private func span(_ start: Double, _ end: Double, _ app: String, domain: String? = nil) -> ScreenSpan {
        var span = ScreenSpan(ActivitySpan(start: Date(timeIntervalSince1970: start), end: Date(timeIntervalSince1970: end), bundleID: "synthetic." + app.lowercased(), appName: app))
        span.domain = domain
        return span
    }
    private func day(_ spans: [ScreenSpan]) -> ScreenDay {
        ScreenDay(date: "2026-11-02", dayStart: 0, dayEnd: 86400, timeZone: "UTC", summary: nil, spans: spans, blocks: [], insights: [])
    }

    @Test func cachesTheServerStateAndRefusesEditsOffline() async {
        let folder = directory(), server = FakeProjectsServer()
        server.state = ProjectsState(projects: [BtdProject(tag: "calc", color: "#4F6BED")])
        let model = ProjectsModel(directory: folder, transport: server)
        await model.refresh()
        #expect(model.online && model.canEdit)
        #expect(await model.promote("fys"))
        #expect(server.writes.map(\.0) == ["promote"])

        server.offline = true
        let reopened = ProjectsModel(directory: folder, transport: server)
        #expect(reopened.state.projects.map(\.tag) == ["calc", "fys"])
        await reopened.refresh()
        #expect(!reopened.online && !reopened.canEdit)
        #expect(await reopened.promote("ip") == false)
        #expect(reopened.error?.contains("connection") == true)
        #expect(server.writes.count == 1)
    }

    @Test func aRefusedWriteReloadsTheSavedState() async {
        let server = FakeProjectsServer()
        server.state = ProjectsState(projects: [BtdProject(tag: "calc", color: "#4F6BED")])
        let model = ProjectsModel(directory: directory(), transport: server)
        await model.refresh()
        #expect(await model.demote("calc") == false)
        #expect(model.error != nil)
        #expect(model.state.projects.count == 1)
    }

    @Test func turningARuleOffEndsItYesterday() async {
        let server = FakeProjectsServer()
        server.state = ProjectsState(projects: [BtdProject(tag: "fys", color: "#4F6BED")])
        let model = ProjectsModel(directory: directory(), transport: server)
        await model.refresh()
        #expect(await model.addRule(kind: .app, pattern: "  Granola ", project: "fys", from: "2026-09-01"))
        let rule = model.state.rules[0]
        #expect(rule.pattern == "Granola")
        #expect(ProjectsModel.enabled(rule, today: "2026-11-02"))
        #expect(await model.setEnabled(rule, false, today: "2026-11-02"))
        #expect(model.state.rules[0].to == "2026-11-01")
        #expect(!ProjectsModel.enabled(model.state.rules[0], today: "2026-11-02"))
        #expect(ProjectsModel.day(before: "2026-03-01") == "2026-02-28")
        #expect(await model.addRule(kind: .app, pattern: "   ", project: "fys", from: "2026-09-01") == false)
    }

    @Test func attributesWithTimersAndPeriods() async {
        let server = FakeProjectsServer()
        server.state = ProjectsState(projects: [BtdProject(tag: "calc", color: "#4F6BED"), BtdProject(tag: "ip", color: "#2E9E6B")],
                                     rules: [ProjectRule(id: "r", kind: .site, pattern: "webwork.jhu.edu", project: "calc", from: "2026-09-01", createdAt: "2026-09-01T00:00:00.000Z")])
        let model = ProjectsModel(directory: directory(), transport: server)
        await model.refresh()
        let session = ProjectTimerSession(id: "s", project: "IP", itemId: "item-1", title: "Synthetic homework", deviceId: "synthetic", startedAt: Date(timeIntervalSince1970: 3600),
                                          status: .running, lastHeartbeatAt: Date(timeIntervalSince1970: 3600), segments: [ProjectTimerSegment(start: Date(timeIntervalSince1970: 3600), end: nil)], revision: 1)
        let screen = day([span(0, 1800, "Safari", domain: "webwork.jhu.edu"), span(1800, 3600, "Notes")])
        #expect(await model.assign(start: 1800, end: 2700, project: "calc"))
        await model.loadPeriods(from: 0, to: 86400)
        let result = model.attribute(day: screen, sessions: [session], now: Date(timeIntervalSince1970: 5400))
        #expect(result.projects == [ProjectTotal(project: "calc", seconds: 2700, manual: 900, timer: 0, rule: 1800),
                                    ProjectTotal(project: "ip", seconds: 1800, manual: 0, timer: 1800, rule: 0)])
        #expect(result.total == 5400)
        // The session's tag takes the project's stored spelling; its work item gets its own total.
        #expect(result.tasks == [TaskTotal(taskId: "item-1", project: "ip", seconds: 1800)])
        var plain = session; plain.itemId = nil
        #expect(model.attribute(day: screen, sessions: [plain], now: Date(timeIntervalSince1970: 5400)).tasks.isEmpty)
        // A Plane project finds the btd project that stands for it.
        server.state.projects[1].planeId = "plane-ip"; server.state.projects[1].name = "Intermediate Programming"
        await model.refresh()
        #expect(model.project(planeId: "plane-ip")?.tag == "ip" && model.project(planeId: "elsewhere") == nil && model.project(planeId: nil) == nil)
        #expect(model.project("IP")?.title == "Intermediate Programming" && model.project("calc")?.title == "#calc")
    }

    @Test func syntheticModelsChangeOnlyInMemory() async {
        let model = ProjectsModel(synthetic: ProjectsState())
        #expect(model.canEdit)
        #expect(await model.promote("#calc"))
        #expect(await model.addRule(kind: .title, pattern: "Problem set", project: "calc", from: "2026-09-01"))
        #expect(await model.archive("calc", on: "2026-12-20"))
        #expect(model.state.rules[0].to == "2026-12-20")
        #expect(await model.assign(start: 0, end: 60, project: "calc"))
        #expect(model.periods.count == 1)
        #expect(await model.demote("calc"))
        #expect(model.state.rules.isEmpty)
    }

    @Test func suggestionsAcceptDismissAndTotalsLoad() async throws {
        let server = FakeProjectsServer()
        server.state = ProjectsState(projects: [BtdProject(tag: "calc", color: "#4F6BED")])
        let suggestion = RuleSuggestion(kind: .title, pattern: "Problem Set", project: "calc", periods: 3, seconds: 5400, from: "2026-10-20")
        server.suggestions = [suggestion, RuleSuggestion(kind: .app, pattern: "com.updf", project: "calc", periods: 3, seconds: 600, from: "2026-10-21")]
        server.totals = ProjectRangeTotals(from: "", to: "", days: [], projects: [ProjectTotal(project: "calc", seconds: 7200, manual: 0, timer: 3600, rule: 3600)],
                                           tasks: [], unassigned: [], leftOut: LeftOut(leisure: 0, idle: 0), total: 7200)
        let model = ProjectsModel(directory: directory(), transport: server)
        await model.refresh()
        await model.loadSuggestions(today: "2026-11-02")
        #expect(model.suggestions.count == 2)
        #expect(await model.accept(suggestion))
        #expect(server.writes.last?.1["from"] == .string("2026-10-20"))
        #expect(model.suggestions.map(\.pattern) == ["com.updf"])
        #expect(await model.dismiss(model.suggestions[0]))
        #expect(model.suggestions.isEmpty && server.dismissed.first?["project"] == .string("calc"))
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = TimeZone(identifier: "UTC")!; calendar.firstWeekday = 2
        await model.loadTotals(now: Date(timeIntervalSince1970: 1_793_750_400), calendar: calendar) // Wednesday 2026-11-04
        #expect(model.week?.from == "2026-11-02" && model.week?.to == "2026-11-04")
        #expect(model.month?.from == "2026-10-06")
        #expect(model.weekSeconds("#Calc") == 7200 && model.weekSeconds("Daily") == nil)
    }

    @Test func renameRefusesSpacesAndRenamesInMemory() async {
        let model = ProjectsModel(synthetic: ProjectsState(projects: [BtdProject(tag: "calc", color: "#4F6BED")],
            rules: [ProjectRule(id: "r", kind: .app, pattern: "Safari", project: "calc", from: "2026-01-01", createdAt: "2026-01-01T00:00:00.000Z")]))
        #expect(await model.rename("calc", to: "two words") == false)
        #expect(await model.rename("calc", to: "#calc3"))
        #expect(model.state.projects.map(\.tag) == ["calc3"] && model.state.rules[0].project == "calc3")
    }

    @Test func proposalsMatchTheSharedCases() throws {
        struct Case: Decodable { var span: ScreenSpan; var kind: ProjectRule.Kind; var pattern: String }
        struct Fixture: Decodable { var stems: [[String?]]; var cases: [Case] }
        let url = try #require(Bundle.module.url(forResource: "project-proposals", withExtension: "json", subdirectory: "Fixtures"))
        let fixture = try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: url))
        for stem in fixture.stems { #expect(ProjectsModel.titleStem(stem[0]!) == stem[1], "\(stem[0]!)") }
        for item in fixture.cases {
            let (kind, pattern) = ProjectsModel.proposedRule(for: item.span)
            #expect(kind == item.kind && pattern == item.pattern, "\(item.span.appName) \(pattern)")
        }
    }

    @Test func proposesTheMostSpecificMatcher() {
        var value = span(0, 60, "Safari", domain: "www.GitHub.com")
        #expect(ProjectsModel.proposedRule(for: value) == (.site, "github.com"))
        value.page = "github.com/jhu-ip/hw3/issues"
        #expect(ProjectsModel.proposedRule(for: value) == (.site, "github.com/jhu-ip/"))
        value.path = "/Users/synthetic/Vault/Calc III/Lecture 4.md"
        #expect(ProjectsModel.proposedRule(for: value) == (.path, "/Users/synthetic/Vault/Calc III/"))
        #expect(ProjectsModel.proposedRule(for: span(0, 60, "Granola")) == (.app, "synthetic.granola"))
    }
}
