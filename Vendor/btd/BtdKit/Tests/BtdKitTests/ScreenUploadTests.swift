import Foundation
import Testing
@testable import BtdKit

@Suite struct ScreenUploadTests {
    private var calendar: Calendar {
        var value = Calendar(identifier: .gregorian)
        value.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        return value
    }

    private func span(_ start: Date, _ end: Date, _ name: String = "Editor") -> ActivitySpan {
        ActivitySpan(start: start, end: end, bundleID: "synthetic.\(name)", appName: name,
                     title: "Synthetic \(name)", path: "/synthetic/\(name)", domain: "example.test")
    }

    @Test func overlapsRetainUnionAndDeterministicMetadata() throws {
        let date = try #require(DayKey.date(from: "2026-10-28", calendar: calendar))
        func interval(_ a: Double, _ b: Double, _ name: String) -> ActivitySpan {
            span(date.addingTimeInterval(a), date.addingTimeInterval(b), name)
        }
        let source = [interval(100, 300, "Tail"), interval(0, 120, "First"),
                      interval(20, 60, "Nested"), interval(0, 120, "Duplicate"),
                      interval(300, 360, "Adjacent"), interval(400, 450, "Gap")]
        let upload = ScreenUpload(deviceId: "synthetic", deviceName: "Test", date: date, spans: source, calendar: calendar)
        #expect(upload.spans.map(\.appName) == ["First", "Tail", "Adjacent", "Gap"])
        #expect(upload.spans.map { $0.start - date.timeIntervalSince1970 } == [0, 120, 300, 400])
        #expect(upload.spans.map { $0.end - $0.start }.reduce(0, +) == 410)
        for value in upload.spans {
            #expect(value.bundleId == "synthetic.\(value.appName)")
            #expect(value.title == "Synthetic \(value.appName)")
            #expect(value.path == "/synthetic/\(value.appName)")
            #expect(value.domain == "example.test")
        }
        // Raw recordings stay intact, while local and remote projections agree.
        #expect(source[0].start == date.addingTimeInterval(100))
        #expect(ScreenDay.local(date: date, spans: source, calendar: calendar).summary?.total == 410)
        let again = ScreenUpload(deviceId: "synthetic", deviceName: "Test", date: date, spans: source, calendar: calendar)
        #expect(try BtdJSON.encoder().encode(upload) == BtdJSON.encoder().encode(again))
    }

    @Test(arguments: [("2026-03-08", 23), ("2026-11-01", 25)])
    func crossDayClippingUsesCalendarBoundaries(key: String, hours: Int) throws {
        let date = try #require(DayKey.date(from: key, calendar: calendar))
        let end = try #require(calendar.date(byAdding: .day, value: 1, to: date))
        let source = [span(date.addingTimeInterval(-30), date.addingTimeInterval(60)),
                      span(end.addingTimeInterval(-60), end.addingTimeInterval(30)),
                      span(date.addingTimeInterval(-60), date), span(end, end.addingTimeInterval(60)),
                      span(date, date), span(end, date)]
        let upload = ScreenUpload(deviceId: "synthetic", deviceName: "Test", date: date, spans: source, calendar: calendar)
        #expect(upload.dayEnd - upload.dayStart == hours * 3600)
        #expect(upload.date == key)
        #expect(upload.timeZone == calendar.timeZone.identifier)
        #expect(upload.spans.count == 2)
        #expect(upload.spans.first?.start == Double(upload.dayStart))
        #expect(upload.spans.last?.end == Double(upload.dayEnd))
        #expect(upload.spans.reduce(0) { $0 + $1.end - $1.start } == 120)
    }

    @Test(arguments: [Double.infinity, -Double.infinity, Double.nan])
    func nonfiniteTimestampsFailEncodingRatherThanDisappear(value: Double) throws {
        let date = try #require(DayKey.date(from: "2026-10-28", calendar: calendar))
        for source in [span(Date(timeIntervalSince1970: value), date), span(date, Date(timeIntervalSince1970: value))] {
            let upload = ScreenUpload(deviceId: "synthetic", deviceName: "Test", date: date, spans: [source], calendar: calendar)
            #expect(upload.spans.count == 1)
            #expect(throws: (any Error).self) { try BtdJSON.encoder().encode(upload) }
        }
    }
}
