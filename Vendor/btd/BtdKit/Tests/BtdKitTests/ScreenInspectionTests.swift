import Foundation
import Testing
@testable import BtdKit

struct ScreenInspectionTests {
    @Test func hoverBreakdownClipsCrossHourActivityAndFiltersCategory() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let start = try #require(BtdJSON.date("2026-10-28T00:00:00Z"))
        let day = ScreenDay.local(date: start, spans: [
            ActivitySpan(start: start.addingTimeInterval(3300), end: start.addingTimeInterval(3900), bundleID: "com.apple.dt.Xcode", appName: "Xcode", title: "Chart.swift"),
            ActivitySpan(start: start.addingTimeInterval(3900), end: start.addingTimeInterval(4200), bundleID: "com.apple.Safari", appName: "Safari", title: "Research", domain: "wikipedia.org"),
        ], calendar: calendar)
        let first = try #require(day.breakdown(from: start.timeIntervalSince1970, to: start.timeIntervalSince1970 + 3600))
        let second = try #require(day.breakdown(from: start.timeIntervalSince1970 + 3600, to: start.timeIntervalSince1970 + 7200))
        #expect(first.total == 300)
        #expect(second.total == 600)
        #expect(first.total + second.total == day.summary?.total)
        #expect(second.categories == ["code": 300, "research": 300])
        #expect(second.windows?.first(where: { $0.label == "Chart.swift" })?.seconds == 300)
        #expect(second.domains.first?.label == "wikipedia.org")
        let filtered = day.breakdown(from: start.timeIntervalSince1970, to: start.timeIntervalSince1970 + 7200, category: "research")
        #expect(filtered?.total == 300)
        #expect(filtered?.apps.count == 1)
        #expect(day.breakdown(from: 0, to: 1)?.total == 0)
    }
    @Test func statsRespectIdleAndFocusInterruptionBoundaries() throws {
        let date = try #require(BtdJSON.date("2026-10-28T00:00:00Z"))
        func span(_ start: Double, _ end: Double, _ bundle: String = "com.apple.dt.Xcode") -> ScreenSpan {
            ScreenSpan(ActivitySpan(start: date.addingTimeInterval(start), end: date.addingTimeInterval(end), bundleID: bundle, appName: "Synthetic"))
        }
        let stats = ScreenActivityStats(spans: [span(0, 900), span(900, 960, "com.apple.mail"), span(960, 1800), span(2100, 2700), span(2700, 2790, "com.apple.mail"), span(2790, 3390)])
        #expect(stats.first == date.timeIntervalSince1970)
        #expect(stats.sittings.count == 2)
        #expect(stats.longestBreak?.seconds == 300)
        #expect(stats.longestFocus?.seconds == 1800)
        #expect(stats.focusSessions.map(\.seconds) == [1800, 600, 600])
        #expect(ScreenActivityStats(spans: []).first == nil)
        #expect(ScreenActivityStats(spans: []).longestFocus == nil)
    }
}
