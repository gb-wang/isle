import Foundation
import Testing
@testable import BtdKit

struct ScreenReportTests {
    private let zone = TimeZone(identifier: "America/New_York")!
    private var calendar: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = zone; return c }
    /// A synthetic Sunday: focused code all morning, a long break, then an evening of entertainment.
    private func day() -> ScreenDay {
        let start = calendar.date(from: DateComponents(year: 2026, month: 10, day: 25, hour: 7))!
        func at(_ hours: Double) -> Date { start.addingTimeInterval(hours * 3600) }
        var spans: [ActivitySpan] = []
        spans.append(ActivitySpan(start: at(0), end: at(1.75), bundleID: "com.apple.dt.Xcode", appName: "Xcode", title: "Synthetic.swift"))
        spans.append(ActivitySpan(start: at(1.75), end: at(2), bundleID: "com.apple.Preview", appName: "Preview"))
        spans.append(ActivitySpan(start: at(2), end: at(3), bundleID: "com.apple.dt.Xcode", appName: "Xcode"))
        // A long lunch away from the Mac, then a second session.
        spans.append(ActivitySpan(start: at(5), end: at(6.5), bundleID: "com.apple.iBooksX", appName: "Books"))
        spans.append(ActivitySpan(start: at(6.5), end: at(7), bundleID: "com.apple.dt.Xcode", appName: "Xcode"))
        // Evening: entertainment past 10 pm.
        spans.append(ActivitySpan(start: at(13), end: at(16.5), bundleID: "com.reddit.Reddit", appName: "Reddit"))
        return ScreenDay.local(date: start, spans: spans, calendar: calendar)
    }

    @Test func reportSplitsPeriodsAndScoresTheDay() throws {
        let report = ScreenDayReport(day: day(), history: [], tasksDone: 3)
        #expect(report.total == 8.5 * 3600)
        #expect(report.periods.count == 3)
        #expect(report.periods.map(\.title) == ["Morning code", "Afternoon reading and code", "Evening entertainment"])
        #expect(report.periods.filter(\.best).count == 1)
        #expect(report.periods.first(where: \.best)?.category == "code")
        #expect((0...100).contains(report.score))
        #expect(report.periods[0].score > report.periods[2].score)
        #expect(report.persona.title == "Night owl")
        #expect(report.headline == "Code by day, entertainment by night")
        #expect(report.usualDelta == nil)
        #expect(report.summary.contains("Reddit took 3h 30m"))
        #expect(report.tomorrow.first?.hasPrefix("Reddit took 3h 30m") == true)
        #expect(report.wentWell.contains("Finished 3 tasks"))
        #expect(report.curve.count == Int((report.axisEnd - report.axisStart) / 900))
        #expect(report.curve.contains { $0.level == 1 && $0.period == 0 })
        #expect(report.breakMark != nil)
    }

    @Test func badgesFollowTheCatalogRules() throws {
        let report = ScreenDayReport(day: day(), history: [], tasksDone: 3)
        let earned = Set(report.badges.map(\.id))
        #expect(earned.isSuperset(of: ["deep-diver", "maker", "bookworm", "early-bird", "night-owl", "break-taker", "finisher"]))
        #expect(!earned.contains("light-touch"))
        #expect(report.badges.first { $0.id == "finisher" }?.detail == "3 tasks done")
        // Earned and locked partition the catalog in catalog order.
        #expect((report.badges + report.locked).count == ScreenDayReport.catalog.count)
        #expect(report.locked.allSatisfy { $0.detail == $0.rule })
        #expect(Set(report.badges.map(\.id)).isDisjoint(with: report.locked.map(\.id)))
    }

    @Test func usualComparesWithTheMedianOfEarlierDays() throws {
        let report = ScreenDayReport(day: day(), history: [4 * 3600, 6 * 3600, 8 * 3600, 360])
        #expect(report.usualDelta == 2.5 * 3600)
        #expect(report.summary.contains("2h 30m more than your usual 6h"))
    }

    /// The same synthetic day the TypeScript engine reads in shared/lib/screenReport.test.ts.
    @Test func sharedFixtureMatchesTheTypeScriptEngine() throws {
        struct Fixture: Decodable {
            struct Input: Decodable { let date: String; let timeZone: String; let dayStart: Double; let dayEnd: Double; let spans: [ScreenSpan]; let history: [Double]; let tasksDone: Int }
            struct Period: Decodable { let title: String; let score: Int; let best: Bool; let emoji: String; let summary: String }
            struct Expected: Decodable {
                let score: Int; let persona: String; let headline: String; let summary: String; let total: Double; let usualDelta: Double?
                let periods: [Period]; let wentWell: [String]; let tomorrow: [String]; let badges: [String]
                let axisStart: Double; let axisEnd: Double; let curveLevels: [Double]; let curvePeriods: [Int?]; let breakMark: Double?
            }
            let input: Input; let expected: Expected
        }
        let url = try #require(Bundle.module.url(forResource: "screen-report", withExtension: "json", subdirectory: "Fixtures"))
        let fixture = try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: url))
        let input = fixture.input, expected = fixture.expected
        let day = ScreenDay(date: input.date, dayStart: input.dayStart, dayEnd: input.dayEnd, timeZone: input.timeZone, summary: nil, spans: input.spans, blocks: [], insights: [])
        let report = ScreenDayReport(day: day, history: input.history, tasksDone: input.tasksDone)
        #expect(report.score == expected.score)
        #expect(report.persona.title == expected.persona)
        #expect(report.headline == expected.headline)
        #expect(report.summary == expected.summary)
        #expect(report.total == expected.total)
        #expect(report.usualDelta == expected.usualDelta)
        #expect(report.periods.map(\.title) == expected.periods.map(\.title))
        #expect(report.periods.map(\.score) == expected.periods.map(\.score))
        #expect(report.periods.map(\.best) == expected.periods.map(\.best))
        #expect(report.periods.map(\.emoji) == expected.periods.map(\.emoji))
        #expect(report.periods.map(\.summary) == expected.periods.map(\.summary))
        #expect(report.wentWell == expected.wentWell)
        #expect(report.tomorrow == expected.tomorrow)
        #expect(report.badges.map { "\($0.id): \($0.detail)" } == expected.badges)
        #expect(report.axisStart == expected.axisStart && report.axisEnd == expected.axisEnd)
        #expect(report.curve.map { ($0.level * 1000).rounded() / 1000 } == expected.curveLevels)
        #expect(report.curve.map(\.period) == expected.curvePeriods)
        #expect(report.breakMark == expected.breakMark)
    }

    /// A report serialized by the server decodes into the native type.
    @Test func serverResponseDecodes() throws {
        let url = try #require(Bundle.module.url(forResource: "screen-report-response", withExtension: "json", subdirectory: "Fixtures"))
        let response = try BtdJSON.decoder().decode(ScreenReportResponse.self, from: Data(contentsOf: url))
        #expect(response.status == "ready" && response.error == nil)
        #expect(response.report.headline == "Code by day, entertainment by night")
        #expect(response.report.writtenBy == "claude-haiku-5-5")
        #expect(response.report.periods.filter(\.best).count == 1)
        #expect(response.report.curve.contains { $0.period == nil })
        #expect(response.report.locked.allSatisfy { $0.detail == $0.rule })
    }

    @Test func emptyDayHasNoBadgesOrNotes() {
        let start = calendar.date(from: DateComponents(year: 2026, month: 10, day: 25))!
        let report = ScreenDayReport(day: ScreenDay.local(date: start, spans: [], calendar: calendar))
        #expect(report.isEmpty)
        #expect(report.score == 0)
        #expect(report.badges.isEmpty)
        #expect(report.wentWell.isEmpty && report.tomorrow.isEmpty)
        #expect(report.periods.isEmpty)
    }
}
