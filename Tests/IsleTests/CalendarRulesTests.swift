import BtdKit
import Foundation
import Testing

// btd's web calendar cases (web/src/ui/calendar/model.test.ts), with the same dates and
// answers, run against Isle's copy of the rules. All data is synthetic.

private func zone(_ id: String) -> Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: id)!
    return calendar
}

private func instant(_ text: String) -> Date { BtdJSON.date(text)! }

private func event(_ id: String, _ start: String, _ end: String, allDay: Bool = false, meeting: String? = nil) -> CalendarEvent {
    CalendarEvent(id: id, calendarId: "c", title: id, start: start, end: end, allDay: allDay, meeting: meeting)
}

private let states = [
    PlaneState(id: "back", name: "back", group: .backlog, isDefault: true, sequence: 1),
    PlaneState(id: "todo", name: "todo", group: .unstarted, sequence: 2),
    PlaneState(id: "doing", name: "doing", group: .started, sequence: 2.5),
    PlaneState(id: "done", name: "done", group: .completed, sequence: 3),
    PlaneState(id: "gone", name: "gone", group: .cancelled, sequence: 4),
]

private func item(_ id: String, state: String = "todo", priority: PlanePriority = .none, due: String? = nil, completedAt: String? = nil) -> PlaneItem {
    PlaneItem(id: id, projectId: "p", identifier: "SYN-\(id)", title: "Synthetic \(id)", state: states.first { $0.id == state },
              priority: priority, due: due, completedAt: completedAt.map(instant))
}

@Suite("Calendar days")
struct CalendarDaysTests {
    @Test("a month shows six weeks from the week holding the first; a week starts on the chosen day")
    func visibleDays() {
        let month = CalendarDays.visible(.month, anchor: "2026-11-18", firstDay: 0)
        #expect(month.count == 42)
        #expect(month.first == "2026-11-01")
        #expect(month.last == "2026-12-12")
        #expect(CalendarDays.visible(.month, anchor: "2026-11-18", firstDay: 1).first == "2026-10-26")
        #expect(CalendarDays.visible(.week, anchor: "2026-11-18", firstDay: 1)
            == ["2026-11-16", "2026-11-17", "2026-11-18", "2026-11-19", "2026-11-20", "2026-11-21", "2026-11-22"])
        #expect(CalendarDays.visible(.day, anchor: "2026-11-18", firstDay: 0) == ["2026-11-18"])
    }

    @Test("stepping moves by a month, a week or a day")
    func stepping() {
        #expect(CalendarDays.step(.month, anchor: "2026-01-31", direction: 1) == "2026-02-01")
        #expect(CalendarDays.step(.month, anchor: "2026-01-15", direction: -1) == "2025-12-01")
        #expect(CalendarDays.step(.week, anchor: "2026-11-18", direction: -1) == "2026-11-11")
        #expect(CalendarDays.step(.day, anchor: "2026-12-31", direction: 1) == "2027-01-01")
    }

    @Test("five days are Monday to Friday of the week, stepping a week at a time")
    func fiveDays() {
        #expect(CalendarDays.visible(.fiveDay, anchor: "2026-11-18", firstDay: 0)
            == ["2026-11-16", "2026-11-17", "2026-11-18", "2026-11-19", "2026-11-20"])
        #expect(CalendarDays.visible(.fiveDay, anchor: "2026-11-22", firstDay: 0).first == "2026-11-16")
        #expect(CalendarDays.step(.fiveDay, anchor: "2026-11-18", direction: 1) == "2026-11-25")
    }

    @Test("day arithmetic doesn't slip across daylight saving or the year")
    func arithmetic() {
        #expect(CalendarDays.add("2026-03-07", 1) == "2026-03-08")
        #expect(CalendarDays.add("2026-11-01", 1) == "2026-11-02")
        #expect(CalendarDays.add("2027-01-01", -1) == "2026-12-31")
        #expect(CalendarDays.weekday("2026-11-01") == 0)
        #expect(CalendarDays.startOfWeek("2026-11-22", firstDay: 1) == "2026-11-16")
        #expect(CalendarDays.firstDay(zone("UTC")) == Calendar(identifier: .gregorian).firstWeekday - 1)
    }
}

@Suite("Calendar day list")
struct AgendaTests {
    @Test("open items land on their due day, completed ones on their local completion day, overdue ones also under today")
    func itemsByDay() {
        let newYork = zone("America/New_York")
        let plane = PlaneModel(preview: [
            item("due", priority: .low, due: "2026-11-11"),
            item("urgent", priority: .urgent, due: "2026-11-11"),
            item("late", due: "2026-11-02"),
            // 22:30 on the 10th in New York is the 11th in UTC.
            item("done", state: "done", due: "2026-11-01", completedAt: "2026-11-11T03:30:00.000Z"),
            item("cancelled", state: "gone", completedAt: "2026-11-10T12:00:00.000Z"),
        ], projects: [])
        let events = CalendarModel(preview: [], sources: [], briefDays: [], screen: [:], scores: [:])
        let now = instant("2026-11-10T15:00:00.000Z")
        func day(_ key: String, selected: String) -> AgendaDay {
            Agenda.day(key, today: "2026-11-10", selected: selected, events: events, plane: plane, now: now, calendar: newYork)
        }

        #expect(day("2026-11-11", selected: "2026-11-10").due.map(\.id) == ["urgent", "due"])
        #expect(day("2026-11-10", selected: "2026-11-10").done.map(\.id) == ["done"])
        #expect(day("2026-11-10", selected: "2026-11-10").overdue.map(\.id) == ["late"])
        // Overdue items show under today only, finished ones under the selected day only.
        #expect(day("2026-11-11", selected: "2026-11-10").overdue.isEmpty)
        #expect(day("2026-11-10", selected: "2026-11-09").done.isEmpty)
    }

    @Test("the list keeps the selected day and the later days that hold plans, all-day events first")
    func list() {
        let calendar = Calendar.current
        func local(_ day: String, _ hour: Int) -> String {
            BtdJSON.instant(calendar.date(bySettingHour: hour, minute: 0, second: 0, of: DayKey.date(from: day, calendar: calendar)!)!)
        }
        let events = CalendarModel(preview: [
            event("Lecture", local("2026-11-13", 11), local("2026-11-13", 12)),
            event("Holiday", "2026-11-13", "2026-11-14", allDay: true),
        ], sources: [], briefDays: [], screen: [:], scores: [:])
        let plane = PlaneModel(preview: [item("late", due: "2026-11-02"), item("soon", due: "2026-11-11")], projects: [])
        let now = calendar.date(bySettingHour: 9, minute: 0, second: 0, of: DayKey.date(from: "2026-11-10", calendar: calendar)!)!

        let days = Agenda.list(from: "2026-11-09", today: "2026-11-10", events: events, plane: plane, days: 7, now: now, calendar: calendar)
        #expect(days.map(\.day) == ["2026-11-09", "2026-11-10", "2026-11-11", "2026-11-13"])
        #expect(days[0].isEmpty)
        #expect(days[1].overdue.map(\.id) == ["late"])
        #expect(days[3].allDay.map(\.title) == ["Holiday"])
        #expect(days[3].timed.map(\.title) == ["Lecture"])
        #expect(Agenda.next(after: now.addingTimeInterval(3 * 86400), events: events, calendar: calendar)?.title == "Lecture")
    }
}

@Suite("Hour grid and meetings")
struct TimedLayoutTests {
    @Test("overlapping events share the width; the rest take it all")
    func overlapping() {
        let blocks = TimedLayout.blocks([
            event("a", "2026-11-10T09:00:00Z", "2026-11-10T10:00:00Z"),
            event("b", "2026-11-10T09:30:00Z", "2026-11-10T11:00:00Z"),
            event("c", "2026-11-10T10:15:00Z", "2026-11-10T10:45:00Z"),
            event("d", "2026-11-10T13:00:00Z", "2026-11-10T13:05:00Z"),
            event("all", "2026-11-10", "2026-11-11", allDay: true),
        ], day: "2026-11-10", calendar: zone("UTC"))
        #expect(blocks.map { [$0.event.id, "\($0.top)", "\($0.height)", "\($0.column)", "\($0.columns)"] } == [
            ["a", "540", "60", "0", "2"], ["b", "570", "90", "1", "2"], ["c", "615", "30", "0", "2"], ["d", "780", "15", "0", "1"],
        ])
        // An event that began the day before starts at midnight.
        let night = TimedLayout.blocks([event("night", "2026-11-09T22:00:00Z", "2026-11-10T02:00:00Z")], day: "2026-11-10", calendar: zone("UTC"))
        #expect(night.first?.top == 0)
        #expect(night.first?.height == 120)
    }

    @Test("a meeting can be joined from ten minutes before until it ends")
    func joinable() {
        let call = event("c", "2026-11-20T15:00:00Z", "2026-11-20T15:30:00Z", meeting: "https://meet.google.com/abc-defg-hij")
        #expect(!Meetings.joinable(call, now: instant("2026-11-20T14:49:00Z")))
        #expect(Meetings.joinable(call, now: instant("2026-11-20T14:51:00Z")))
        #expect(!Meetings.joinable(call, now: instant("2026-11-20T15:30:00Z")))
        var plain = call
        plain.meeting = nil
        #expect(!Meetings.joinable(plain, now: instant("2026-11-20T15:10:00Z")))
    }

    @Test("only web links are opened")
    func links() {
        #expect(Meetings.url("https://meet.google.com/abc-defg-hij") != nil)
        #expect(Meetings.url("javascript:alert(1)") == nil)
        #expect(Meetings.url("file:///etc/hosts") == nil)
        #expect(Meetings.url(nil) == nil)
    }
}

@Suite("Calendar text")
struct CalendarTextTests {
    @Test("screen time reads as btd writes it")
    func durations() {
        #expect(CalendarText.duration(6060) == "1h 41m")
        #expect(CalendarText.duration(3180) == "53m")
        #expect(CalendarText.duration(7200) == "2h")
        #expect(CalendarText.duration(0) == "0m")
    }

    @Test("the next event counts down in hours and minutes")
    func countdown() {
        let now = instant("2026-11-20T10:00:00Z")
        #expect(CalendarText.countdown(to: now.addingTimeInterval(117 * 60), now: now) == "in 1 h 57 min")
        #expect(CalendarText.countdown(to: now.addingTimeInterval(5 * 60), now: now) == "in 5 min")
        #expect(CalendarText.countdown(to: now.addingTimeInterval(3600), now: now) == "in 1 h")
        #expect(CalendarText.countdown(to: now.addingTimeInterval(-60), now: now) == "now")
    }

    @Test("categories carry btd's names and colours")
    func categories() {
        #expect(CalendarText.categoryName("research") == "Reading & research")
        #expect(CalendarText.categoryName("something new") == "Other")
        #expect(CalendarText.categoryColor("code") == "#0072f5")
        #expect(CalendarText.weatherSymbol("rain") == "cloud.rain.fill")
    }
}

@Suite("Browsing")
struct CalendarBrowserTests {
    @Test("paging keeps the selected day among the days showing")
    func paging() {
        let browser = CalendarBrowser()
        for mode in CalendarMode.allCases {
            browser.mode = mode
            browser.select("2030-06-12")
            browser.step(1)
            #expect(CalendarDays.visible(mode, anchor: browser.anchor, firstDay: CalendarDays.firstDay()).contains(browser.selected))
            browser.step(-1)
            #expect(CalendarDays.visible(mode, anchor: browser.anchor, firstDay: CalendarDays.firstDay()).contains(browser.selected))
        }
        browser.mode = .week
        browser.select("2030-06-12")
        browser.step(1)
        #expect(browser.anchor == "2030-06-19")
        browser.event = event("x", "2030-06-19T09:00:00Z", "2030-06-19T10:00:00Z")
        browser.today()
        #expect(browser.selected == CalendarDays.today())
        #expect(browser.event == nil)
    }
}
