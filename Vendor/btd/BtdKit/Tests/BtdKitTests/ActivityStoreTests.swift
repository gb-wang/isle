import Foundation
import Testing
@testable import BtdKit

struct ActivityStoreTests {
    @Test func midnightSplitAndCurrentSpanAreDurable() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let start = try #require(BtdJSON.date("2026-10-27T23:30:00Z"))
        let span = ActivitySpan(start: start, end: start.addingTimeInterval(3600), bundleID: "synthetic.app", appName: "Synthetic app")
        let store = ActivityStore(directory: folder); try store.append(span,calendar:calendar)
        #expect(store.total(on:start,calendar:calendar) == 1800)
        #expect(store.total(on:start.addingTimeInterval(3600),calendar:calendar) == 1800)
        let current = ActivitySpan(start:start.addingTimeInterval(3600),end:start.addingTimeInterval(3660),bundleID:"synthetic.app",appName:"Synthetic app")
        try store.setCurrent(current)
        let reopened = ActivityStore(directory:folder)
        #expect(reopened.total(on:start.addingTimeInterval(3600),calendar:calendar) == 1860)
    }
    @Test func nativeBlocksMatchSharedFixture() throws {
        struct Fixture: Decodable { var spans: [ScreenSpan]; var blocks: [ScreenBlock] }
        let url = try #require(Bundle.module.url(forResource:"screen-time",withExtension:"json",subdirectory:"Fixtures"))
        let fixture = try JSONDecoder().decode(Fixture.self,from:Data(contentsOf:url))
        let result = ScreenBlock.group(fixture.spans)
        #expect(result.count == fixture.blocks.count)
        for (actual,expected) in zip(result,fixture.blocks) {
            #expect(actual.summary == expected.summary)
            #expect(actual.category == expected.category)
            #expect(actual.activeSeconds == expected.activeSeconds)
            #expect(actual.start == expected.start && actual.end == expected.end)
        }
    }

    @Test func rangeSummaryIncludesEveryDayAndWindow() throws {
        let start = try #require(BtdJSON.date("2026-10-27T00:00:00Z"))
        let a = ScreenDay.local(date:start,spans:[ActivitySpan(start:start,end:start.addingTimeInterval(600),bundleID:"com.apple.dt.Xcode",appName:"Xcode",title:"A.swift")])
        let b = ScreenDay.local(date:start.addingTimeInterval(86400),spans:[ActivitySpan(start:start.addingTimeInterval(86400),end:start.addingTimeInterval(86700),bundleID:"com.apple.dt.Xcode",appName:"Xcode",title:"B.swift")])
        let merged = ScreenSummary.merge([a.summary,b.summary].compactMap { $0 })
        #expect(merged?.total == 900)
        #expect(merged?.apps.count == 1)
        #expect(merged?.windows?.count == 2)
        #expect(merged?.categories["code"] == 900)
    }

}
