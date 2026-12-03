import Foundation
import Testing
@testable import BtdKit

/// Reads the fixture shared with shared/lib/projects.test.ts; synthetic data only.
struct ProjectAttributionTests {
    struct Fixture: Decodable { var input: AttributionInput; var expected: DayAttribution }
    private func fixture() throws -> Fixture {
        let url = try #require(Bundle.module.url(forResource: "projects", withExtension: "json", subdirectory: "Fixtures"))
        return try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: url))
    }

    @Test func matchesTheSharedFixture() throws {
        let fixture = try fixture()
        let result = ProjectAttribution.attribute(fixture.input)
        #expect(result.pieces == fixture.expected.pieces)
        #expect(result == fixture.expected)
        #expect(result.total == 22000)
    }

    /// Seeded cases from shared/lib/projectsFixture.ts: overlapping devices, ties, idle,
    /// archived and unknown projects, cleared periods and timers.
    @Test func matchesEverySeededCase() throws {
        struct Cases: Decodable { var cases: [Fixture] }
        let url = try #require(Bundle.module.url(forResource: "projects-random", withExtension: "json", subdirectory: "Fixtures"))
        let cases = try JSONDecoder().decode(Cases.self, from: Data(contentsOf: url)).cases
        #expect(cases.count == 80)
        for (index, item) in cases.enumerated() {
            let result = ProjectAttribution.attribute(item.input)
            #expect(result.pieces == item.expected.pieces, "case \(index) pieces")
            #expect(result.projects == item.expected.projects && result.tasks == item.expected.tasks, "case \(index) totals")
            #expect(result.unassigned == item.expected.unassigned && result.leftOut == item.expected.leftOut && result.total == item.expected.total, "case \(index)")
        }
    }

    @Test func encodesAbsentValuesAsNull() throws {
        let piece = try fixture().expected.pieces[0]
        let object = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(piece)) as? [String: Any])
        #expect(object.keys.count == 12)
        #expect(object["taskId"] is NSNull)
    }

    @Test func rangesAddDays() throws {
        let day = try fixture().expected
        let week = ProjectAttribution.merge([day, day])
        #expect(week.total == 44000)
        #expect(week.projects.first == ProjectTotal(project: "calc", seconds: 12600, manual: 3600, timer: 0, rule: 9000))
        #expect(week.pieces.isEmpty)
    }

    @Test func rulesMatchLikeTheServer() {
        func span(_ configure: (inout ScreenSpan) -> Void) -> ScreenSpan {
            var value = ScreenSpan(ActivitySpan(start: Date(timeIntervalSince1970: 0), end: Date(timeIntervalSince1970: 60), bundleID: "com.apple.Safari", appName: "Safari"))
            configure(&value)
            return value
        }
        func rule(_ kind: ProjectRule.Kind, _ pattern: String) -> ProjectRule {
            ProjectRule(id: "r", kind: kind, pattern: pattern, project: "p", from: "2026-01-01", createdAt: "2026-01-01T00:00:00.000Z")
        }
        let page = span { $0.domain = "webwork.jhu.edu"; $0.page = "webwork.jhu.edu/calc3/hw" }
        #expect(ProjectAttribution.matches(rule(.site, "jhu.edu"), page))
        #expect(!ProjectAttribution.matches(rule(.site, "hu.edu"), page))
        #expect(ProjectAttribution.matches(rule(.site, "https://www.webwork.jhu.edu/calc3"), page))
        #expect(!ProjectAttribution.matches(rule(.site, "webwork.jhu.edu/calc3"), span { $0.domain = "webwork.jhu.edu" }))
        #expect(ProjectAttribution.matches(rule(.repo, "github.com/jhu-ip/"), span { $0.repo = "https://github.com/JHU-IP/hw3" }))
        #expect(ProjectAttribution.matches(rule(.app, "safari"), page))
        #expect(!ProjectAttribution.matches(rule(.app, "Saf"), page))
        #expect(ProjectAttribution.matches(rule(.path, "/Users/me/Vault/Calc III/"), span { $0.path = "/Users/me/Vault/calc iii/Lecture 4.md" }))
        #expect(ProjectAttribution.normalizeLocation(" HTTPS://www.GitHub.com/Org/Repo?tab=1#x ") == "github.com/org/repo")
    }
}
