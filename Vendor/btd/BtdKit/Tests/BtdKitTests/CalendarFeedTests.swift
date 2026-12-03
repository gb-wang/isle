import Foundation
import Testing
@testable import BtdKit

struct CalendarFeedTests {
    private var calendar: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "America/New_York")!; return c }
    private func day(_ value: Int) -> Date { calendar.date(from: DateComponents(year: 2026, month: 11, day: value, hour: 12))! }

    @Test func timedEventsLandOnTheirLocalDay() {
        // 23:30 to 00:30 Eastern crosses midnight, so it touches both days.
        let late = CalendarEvent(id: "a", calendarId: "c", title: "Synthetic late call", start: "2026-11-05T04:30:00.000Z", end: "2026-11-05T05:30:00.000Z", allDay: false)
        #expect(late.occurs(on: day(4), calendar: calendar))
        #expect(late.occurs(on: day(5), calendar: calendar))
        #expect(!late.occurs(on: day(6), calendar: calendar))
    }

    @Test func allDayEndIsExclusive() {
        let holiday = CalendarEvent(id: "b", calendarId: "c", title: "Synthetic holiday", start: "2026-11-11", end: "2026-11-12", allDay: true)
        #expect(holiday.occurs(on: day(11)))
        #expect(!holiday.occurs(on: day(12)))
    }

    @Test func dayIndexAgreesWithOccurs() {
        var c = Calendar(identifier: .gregorian); c.timeZone = .current
        let noon = c.date(from: DateComponents(year: 2026, month: 11, day: 10, hour: 12))!
        func at(_ hours: Double) -> String { BtdJSON.instant(noon.addingTimeInterval(hours * 3600)) }
        let events = [
            CalendarEvent(id: "same", calendarId: "c", title: "Synthetic", start: at(1), end: at(2), allDay: false),
            CalendarEvent(id: "midnight", calendarId: "c", title: "Synthetic", start: at(11), end: at(13), allDay: false),
            CalendarEvent(id: "zero", calendarId: "c", title: "Synthetic", start: at(3), end: at(3), allDay: false),
            CalendarEvent(id: "multi", calendarId: "c", title: "Synthetic", start: "2026-11-09", end: "2026-11-13", allDay: true),
            CalendarEvent(id: "bad", calendarId: "c", title: "Synthetic", start: "nonsense", end: "nonsense", allDay: false),
        ]
        let index = CalendarEvent.byDay(events, calendar: c)
        for offset in -5...5 {
            let date = c.date(byAdding: .day, value: offset, to: noon)!
            let expected = Set(events.filter { $0.occurs(on: date, calendar: c) }.map(\.id))
            #expect(Set((index[DayKey.string(for: date, calendar: c)] ?? []).map(\.id)) == expected)
        }
        // All-day events sort first.
        #expect(index[DayKey.string(for: noon, calendar: c)]?.first?.id == "multi")
    }

    @Test func monthGridIsSixMondayFirstWeeks() {
        let dates = CalendarGrid.month(of: day(15), calendar: calendar)
        #expect(dates.count == 42)
        #expect(calendar.component(.weekday, from: dates[0]) == 2)
        #expect(DayKey.string(for: dates[0], calendar: calendar) == "2026-10-26")
    }

    @Test func decodesServerPayloads() throws {
        let events = ##"{"connected":true,"syncedAt":"2026-11-03T12:00:00.000Z","error":null,"calendars":[{"id":"c","name":"Personal","color":"#4f9d8f"}],"events":[{"id":"e1","calendarId":"c","title":"Synthetic","start":"2026-11-04T20:00:00.000Z","end":"2026-11-04T21:00:00.000Z","allDay":false,"location":null,"link":null}]}"##
        let feed = try BtdJSON.decoder().decode(CalendarEventsResponse.self, from: Data(events.utf8))
        #expect(feed.events.first?.startDate == BtdJSON.date("2026-11-04T20:00:00.000Z"))
        // An imported brief may have only the weather and mood line.
        let brief = #"{"brief":{"date":"2026-10-01","mood_line":"Synthetic.","weather":{"today":{"headline":"Sun","detail":"x","high":60,"low":50,"glyph":"sun","precip_chance":5},"tomorrow":{"label":"Fri","brief":"x","high":61,"low":51},"day_after":{"label":"Sat","brief":"x","high":62,"low":52},"alerts":[]},"spotify":{"track_id":"synthetic","mood":"calm"}},"enabled":false,"buildHour":8,"lastBuild":null}"#
        let reply = try BtdJSON.decoder().decode(MorningBriefResponse.self, from: Data(brief.utf8))
        #expect(reply.brief?.weather.today.precipChance == 5)
        #expect(reply.brief?.news.isEmpty == true)
        #expect(reply.brief?.spotifyURL?.absoluteString == "https://open.spotify.com/track/synthetic")
        let days = #"{"date":"2026-11-04","forecast":true,"mood":null,"weather":{"glyph":"fog","high":74,"low":60,"headline":"Fog"},"alerts":0}"#
        #expect(try BtdJSON.decoder().decode(BriefDay.self, from: Data(days.utf8)).forecast)
    }
}

/// Answers calendar requests from memory; screen time can be held back.
private final class CalendarStub: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var requests: [String] = []
    nonisolated(unsafe) static var holdScreenTime = false
    nonisolated(unsafe) static var failAll = false
    nonisolated(unsafe) static var held: [CalendarStub] = []
    private static let lock = NSLock()
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    static func reset() { lock.withLock { requests = []; holdScreenTime = false; failAll = false; held = [] } }
    static func count() -> Int { lock.withLock { requests.count } }
    static func release() { for stub in lock.withLock({ let all = held; held = []; return all }) { stub.answer() } }
    override func startLoading() {
        let path = request.url?.path ?? ""
        let hold = Self.lock.withLock { () -> Bool in
            Self.requests.append(path)
            if Self.holdScreenTime && path.hasSuffix("screen-time/overview") { Self.held.append(self); return true }
            return false
        }
        if !hold { answer() }
    }
    private func answer() {
        guard let url = request.url else { return }
        if Self.lock.withLock({ Self.failAll }) { client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet)); return }
        let path = url.path
        let body: String
        if path.hasSuffix("calendar/events") {
            body = ##"{"connected":true,"calendars":[{"id":"c","name":"Synthetic","color":"#4f9d8f"}],"events":[{"id":"e1","calendarId":"c","title":"Synthetic","start":"2026-11-04T20:00:00.000Z","end":"2026-11-04T21:00:00.000Z","allDay":false}]}"##
        } else if path.hasSuffix("brief/days") { body = #"{"days":[]}"# }
        else if path.hasSuffix("screen-time/overview") { body = #"{"days":[]}"# }
        else { body = "[]" }
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

@Suite(.serialized) @MainActor struct CalendarLoadTests {
    private let from = BtdJSON.date("2026-11-01T12:00:00.000Z")!, to = BtdJSON.date("2026-11-30T12:00:00.000Z")!
    private let day = BtdJSON.date("2026-11-04T20:30:00.000Z")!
    private func model() throws -> CalendarModel {
        CalendarStub.reset()
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [CalendarStub.self]
        let api = BtdAPIClient(configuration: try BtdSession(server: URL(string: "http://127.0.0.1:9")!, account: "synthetic"), token: "synthetic", session: URLSession(configuration: config))
        return CalendarModel(api: api, directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
    }

    @Test func eventsAppearBeforeSlowScreenTime() async throws {
        let feed = try model()
        CalendarStub.holdScreenTime = true
        let load = Task { await feed.load(from: from, to: to) }
        for _ in 0..<500 where feed.events(on: day).isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        #expect(feed.events(on: day).count == 1)
        #expect(feed.loading)
        CalendarStub.release()
        await load.value
        #expect(!feed.loading)
    }

    @Test func aRecentRangeIsNotFetchedAgain() async throws {
        let feed = try model()
        await feed.load(from: from, to: to)
        let first = CalendarStub.count()
        await feed.load(from: from, to: to)
        #expect(CalendarStub.count() == first)
        await feed.load(from: from, to: to, force: true)
        #expect(CalendarStub.count() == first * 2)
    }

    @Test func aFailedRefreshKeepsTheLastCopyAndSaysOffline() async throws {
        let feed = try model()
        await feed.load(from: from, to: to)
        CalendarStub.failAll = true
        await feed.load(from: from, to: to, force: true)
        #expect(feed.events(on: day).count == 1)
        #expect(feed.error == "Offline: showing the last copy")
    }

    @Test func cancellingALoadIsNotBeingOffline() async throws {
        let feed = try model()
        CalendarStub.holdScreenTime = true
        let load = Task { await feed.load(from: from, to: to) }
        for _ in 0..<500 where CalendarStub.count() < 4 { try await Task.sleep(for: .milliseconds(10)) }
        load.cancel()
        CalendarStub.failAll = true
        CalendarStub.release()
        await load.value
        #expect(feed.error == nil)
    }
}
