import Foundation
import Testing
@testable import BtdKit

/// Real loopback HTTP against the synthetic local server (`bun run test:local`).
/// Every value is synthetic; project tags carry a random suffix per run.
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["BTD_TEST_SERVER"] != nil))
@MainActor struct ProjectsHTTPTests {
    @Test func projectsRulesPeriodsAndAttributionMatchTheServer() async throws {
        let endpoint = try #require(URL(string: ProcessInfo.processInfo.environment["BTD_TEST_SERVER"] ?? ""))
        guard endpoint.scheme == "http", ["localhost", "127.0.0.1", "::1"].contains(endpoint.host ?? "") else { throw BtdError.insecureServer }
        let api = BtdAPIClient(configuration: try BtdSession(server: endpoint, account: "1"), token: "sk-demo-phase2")
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let suffix = String(UUID().uuidString.lowercased().filter(\.isLetter).prefix(6))
        let calc = "calc" + suffix, ip = "ip" + suffix

        // Projects and rules, with the server's state adopted after each write.
        let projects = ProjectsModel(directory: folder.appendingPathComponent("projects"), transport: api)
        await projects.refresh()
        #expect(projects.online && projects.canEdit)
        #expect(await projects.promote(calc))
        #expect(await projects.promote("#" + ip))
        let calendar = Calendar.current
        let yesterday = calendar.date(byAdding: .day, value: -1, to: calendar.startOfDay(for: .now))!
        let key = DayKey.string(for: yesterday), today = DayKey.string(for: .now)
        #expect(await projects.addRule(kind: .site, pattern: "webwork.jhu.edu/calc3", project: calc, from: key))
        #expect(await projects.addRule(kind: .repo, pattern: "github.com/jhu-ip/", project: ip, from: key))
        #expect(await projects.addRule(kind: .title, pattern: "problem set", project: calc, from: key, countsWhileIdle: true))
        #expect(await projects.addRule(kind: .app, pattern: "Mail", project: ip, from: today))
        let mail = try #require(projects.rules(for: ip).first { $0.pattern == "Mail" })
        // Off on its first day: the server accepts the empty range, and it applies nowhere.
        #expect(await projects.setEnabled(mail, false, today: today))
        #expect(projects.rules(for: ip).first { $0.id == mail.id }?.to == ProjectsModel.day(before: today))
        #expect(projects.rules(for: calc).count == 2 && projects.rules(for: ip).count == 2)
        #expect(projects.rules(for: calc).allSatisfy { $0.to == nil })

        // A recorded day with a page path, a repo and an idle stretch.
        let base = yesterday.timeIntervalSince1970
        func at(_ hours: Double) -> Date { Date(timeIntervalSince1970: base + hours * 3600) }
        let spans = [
            ActivitySpan(start: at(9), end: at(10), bundleID: "com.apple.Safari", appName: "Safari", domain: "webwork.jhu.edu", page: "https://webwork.jhu.edu/calc3/hw?key=synthetic"),
            ActivitySpan(start: at(10), end: at(11), bundleID: "com.vscodium", appName: "VSCodium", title: "main.c", repo: "git@github.com:jhu-ip/hw3.git"),
            ActivitySpan(start: at(11), end: at(12), bundleID: "com.apple.Preview", appName: "Preview", title: "Problem Set 7.pdf", idle: true),
        ]
        try await api.uploadScreenTime(ScreenUpload(deviceId: "synthetic-projects-" + suffix, deviceName: "Synthetic Mac", date: yesterday, spans: spans))
        let day = try await api.screenTimeDay(key)
        #expect(day.spans.contains { $0.page == "webwork.jhu.edu/calc3/hw" })
        #expect(day.spans.contains { $0.repo == "github.com/jhu-ip/hw3" })
        #expect(day.idle?.contains { $0.title == "Problem Set 7.pdf" } == true)

        // An hour recorded on the ip project after the fact, for one work item. It is logged
        // directly: the account's one running timer belongs to the timer HTTP suite.
        let homework = PlaneItem(id: UUID().uuidString.lowercased(), projectId: UUID().uuidString.lowercased(), identifier: "SYN-1", title: "Synthetic homework")
        let taskId = homework.id
        let timer = ProjectTimerModel(directory: folder.appendingPathComponent("timer"), transport: api, deviceId: "synthetic-projects-http")
        await timer.refresh()
        #expect(await timer.log(project: ip, item: homework, segments: [ProjectTimerSegment(start: at(12), end: at(13))]))
        #expect(await !timer.log(project: ip, segments: [ProjectTimerSegment(start: at(12.5), end: at(13.5))]))
        #expect(!timer.hasPendingMutation)
        await timer.refresh()

        // Half an hour assigned to calc by hand, and a cleared quarter hour that clears nothing recorded.
        #expect(await projects.assign(start: base + 13 * 3600, end: base + 13.5 * 3600, project: calc))
        #expect(await projects.assign(start: base + 20 * 3600, end: base + 20.25 * 3600, project: nil))
        await projects.loadPeriods(from: base, to: base + 86400)

        // The Mac's own attribution equals the server's, piece for piece.
        func compare() async throws -> DayAttribution {
            let server: DayAttribution = try await api.get("btd/projects/day?date=\(key)")
            let local = projects.attribute(day: try await api.screenTimeDay(key), sessions: timer.allSessions)
            #expect(local.pieces == server.pieces)
            #expect(local == server)
            return server
        }
        var server = try await compare()
        func seconds(_ tag: String) -> Double { server.projects.first { $0.project == tag }?.seconds ?? 0 }
        // calc: the calc3 page hour, the idle problem-set hour it keeps, and half an hour by hand.
        #expect(seconds(calc) == 9000, "\(server.projects)")
        // ip: the repo hour and the logged timer hour.
        #expect(seconds(ip) == 7200, "\(server.projects)")
        #expect(server.tasks.contains { $0.taskId == taskId && $0.project == ip && $0.seconds == 3600 })

        // Range totals decode and agree with the day.
        let range = try #require(await projects.totals(from: key, to: key, timeZone: TimeZone.current.identifier))
        #expect(range.days.count == 1 && range.projects == server.projects && range.total == server.total)

        // Moving the session to another project moves its time; both sides still agree.
        let logged = try #require(timer.allSessions.first { $0.itemId == taskId })
        #expect(logged.project == ip && logged.title == "Synthetic homework")
        #expect(await timer.edit(session: logged, project: calc, segments: logged.segments))
        server = try await compare()
        #expect(seconds(ip) == 3600 && seconds(calc) == 12600, "\(server.projects)")
        let moved = try #require(timer.allSessions.first { $0.itemId == taskId })
        #expect(await timer.edit(session: moved, project: ip, segments: moved.segments))

        // Archiving ends the rules; demoting removes them and the periods stop counting.
        #expect(await projects.archive(ip, on: key))
        #expect(projects.rules(for: ip).allSatisfy { ($0.to ?? "9") <= key })
        #expect(await projects.demote(calc))
        server = try await compare()
        #expect(seconds(calc) == 0)
        #expect(await projects.demote(ip))

        // A cached reopen without a server is view only.
        let offline = ProjectsModel(directory: folder.appendingPathComponent("projects"), transport: nil)
        #expect(offline.state == projects.state && !offline.canEdit)
    }
}
