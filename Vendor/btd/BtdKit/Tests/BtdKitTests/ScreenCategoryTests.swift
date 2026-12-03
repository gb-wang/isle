import Foundation
import Testing
@testable import BtdKit

struct ScreenCategoryTests {
    @Test func approvedAppsAndUtilityToolsUseSharedMappings() {
        let expected = [
            "com.bilingify.readest": "research", "ai.thinkrail.app": "code",
            "btd.gbwang.me": "communication", "me.gbwang.btd.local": "communication",
            "me.gbwang.btd.preview": "communication", "me.gbwang.btd.ios": "communication",
            "com.apple.finder": "utilities", "com.apple.systempreferences": "utilities",
            "com.apple.ActivityMonitor": "utilities", "com.1password.1password": "utilities",
            "com.raycast.macos": "utilities", "com.apple.DiskUtility": "utilities",
            "com.example.unknown": "other",
        ]
        for (bundle, category) in expected {
            let span = ActivitySpan(start: Date(timeIntervalSince1970: 0), end: Date(timeIntervalSince1970: 60),
                                    bundleID: bundle, appName: "Synthetic fixture")
            #expect(ScreenClassifier.category(ScreenSpan(span)) == category)
        }
    }

    @Test func localSummariesSeparateUtilitiesFromUnknownApps() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(secondsFromGMT: 0))
        let date = try #require(DayKey.date(from: "2026-10-29", calendar: calendar))
        let bundles = ["com.bilingify.readest", "ai.thinkrail.app", "btd.gbwang.me", "com.apple.finder", "com.example.unknown"]
        let spans = bundles.enumerated().map { index, bundle in
            ActivitySpan(start: date.addingTimeInterval(Double(index * 60)), end: date.addingTimeInterval(Double((index + 1) * 60)),
                         bundleID: bundle, appName: "Synthetic fixture")
        }
        let day = ScreenDay.local(date: date, spans: spans, calendar: calendar)
        #expect(day.summary?.total == 300)
        #expect(day.summary?.categories == ["research": 60, "code": 60, "communication": 60, "utilities": 60, "other": 60])
        let roundTrip = try BtdJSON.decoder().decode(ScreenDay.self, from: BtdJSON.encoder().encode(day))
        #expect(roundTrip.summary?.categories["utilities"] == 60)
        #expect(roundTrip.spans.count == spans.count)
    }
}
