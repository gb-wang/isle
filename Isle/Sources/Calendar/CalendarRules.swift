import BtdKit
import Foundation
import Observation

// The calendar's rules without views: which days a view shows, where timed events sit
// in the hour grid, what one day of the list holds. They are btd's web calendar's
// (web/src/ui/calendar/model.ts), so IsleTests checks them with btd's own cases.
// Days are local "YYYY-MM-DD" strings throughout, as in btd.

/// One day, Monday to Friday, seven days, or a month.
nonisolated enum CalendarMode: String, CaseIterable, Identifiable, Sendable {
    case day, fiveDay, week, month

    var id: Self { self }

    var label: String {
        switch self {
        case .day: "Day"
        case .fiveDay: "5 Days"
        case .week: "Week"
        case .month: "Month"
        }
    }

    /// What the previous and next buttons move by, for their names ("Next week").
    var unit: String {
        switch self {
        case .day: "day"
        case .fiveDay, .week: "week"
        case .month: "month"
        }
    }
}

nonisolated enum CalendarDays {
    /// Day arithmetic happens at noon UTC, as btd's web does, so no time zone or
    /// daylight saving change can move a date.
    private static let utc: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()

    private static func noon(_ day: String) -> Date? {
        let parts = day.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return utc.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: 12))
    }

    static func add(_ day: String, _ count: Int) -> String {
        guard let date = noon(day), let moved = utc.date(byAdding: .day, value: count, to: date) else { return day }
        return DayKey.string(for: moved, calendar: utc)
    }

    /// 0 is Sunday.
    static func weekday(_ day: String) -> Int {
        noon(day).map { utc.component(.weekday, from: $0) - 1 } ?? 0
    }

    static func startOfWeek(_ day: String, firstDay: Int) -> String {
        add(day, -((weekday(day) - firstDay + 7) % 7))
    }

    static func month(of day: String) -> String { String(day.prefix(7)) }

    static func range(from day: String, count: Int) -> [String] {
        (0..<max(count, 0)).map { add(day, $0) }
    }

    /// The days a view shows: six weeks for a month, seven for a week, Monday to Friday
    /// for five days, one for a day.
    static func visible(_ mode: CalendarMode, anchor: String, firstDay: Int) -> [String] {
        switch mode {
        case .day: [anchor]
        case .fiveDay: range(from: startOfWeek(anchor, firstDay: 1), count: 5)
        case .week: range(from: startOfWeek(anchor, firstDay: firstDay), count: 7)
        case .month: range(from: startOfWeek(month(of: anchor) + "-01", firstDay: firstDay), count: 42)
        }
    }

    /// Where the previous or next button goes.
    static func step(_ mode: CalendarMode, anchor: String, direction: Int) -> String {
        switch mode {
        case .day:
            return add(anchor, direction)
        case .week, .fiveDay:
            return add(anchor, 7 * direction)
        case .month:
            let parts = anchor.split(separator: "-").compactMap { Int($0) }
            guard parts.count == 3,
                  let first = utc.date(from: DateComponents(year: parts[0], month: parts[1], day: 1, hour: 12)),
                  let moved = utc.date(byAdding: .month, value: direction, to: first)
            else { return anchor }
            return DayKey.string(for: moved, calendar: utc)
        }
    }

    /// The Mac's first weekday, counted as btd counts it (0 is Sunday).
    static func firstDay(_ calendar: Calendar = .current) -> Int { calendar.firstWeekday - 1 }

    static func today(_ calendar: Calendar = .current, now: Date = .now) -> String {
        DayKey.string(for: now, calendar: calendar)
    }

    /// Local midnight starting a day.
    static func date(_ day: String, calendar: Calendar = .current) -> Date? {
        DayKey.date(from: day, calendar: calendar)
    }
}

/// A timed event placed in a day's hour grid, in minutes from midnight. Events that
/// overlap share the width.
nonisolated struct TimedBlock: Equatable, Sendable {
    var event: CalendarEvent
    var top: Int
    var height: Int
    var column: Int
    var columns: Int
}

nonisolated enum TimedLayout {
    /// Timed events of one day as blocks. Each cluster of overlapping events is split into
    /// as many columns as it needs; an event shorter than 15 minutes is drawn 15 long.
    static func blocks(_ events: [CalendarEvent], day: String, calendar: Calendar = .current) -> [TimedBlock] {
        func minutes(_ date: Date) -> Int {
            let key = DayKey.string(for: date, calendar: calendar)
            if key < day { return 0 }
            if key > day { return 24 * 60 }
            let parts = calendar.dateComponents([.hour, .minute], from: date)
            return (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
        }
        var spans: [(event: CalendarEvent, top: Int, end: Int)] = events.compactMap { event in
            guard !event.allDay, let start = event.startDate, let end = event.endDate else { return nil }
            let top = minutes(start)
            return (event, top, max(top + 15, minutes(end)))
        }
        spans.sort { $0.top != $1.top ? $0.top < $1.top : $0.end > $1.end }

        var blocks: [TimedBlock] = []
        var cluster: [(event: CalendarEvent, top: Int, end: Int, column: Int)] = []
        var clusterEnd = -1
        func flush() {
            let columns = max(1, (cluster.map(\.column).max() ?? 0) + 1)
            blocks += cluster.map {
                TimedBlock(event: $0.event, top: $0.top, height: $0.end - $0.top, column: $0.column, columns: columns)
            }
            cluster = []
        }
        for span in spans {
            if span.top >= clusterEnd {
                flush()
                clusterEnd = -1
            }
            let used = Set(cluster.filter { $0.end > span.top }.map(\.column))
            var column = 0
            while used.contains(column) { column += 1 }
            cluster.append((span.event, span.top, span.end, column))
            clusterEnd = max(clusterEnd, span.end)
        }
        flush()
        return blocks
    }
}

nonisolated enum Meetings {
    /// A meeting can be joined from ten minutes before it starts until it ends.
    static func joinable(_ event: CalendarEvent, now: Date, lead: TimeInterval = 10 * 60) -> Bool {
        guard event.meeting != nil, !event.allDay, let start = event.startDate, let end = event.endDate else { return false }
        return start.addingTimeInterval(-lead) <= now && now < end
    }

    /// Only http(s) links are ever opened.
    static func url(_ link: String?) -> URL? {
        guard let link, let url = URL(string: link), ["http", "https"].contains(url.scheme?.lowercased() ?? "") else { return nil }
        return url
    }
}

/// What one day of the list holds, in btd's order: all-day events, work items overdue
/// (under today only), work items due, timed events, then work items finished (on the
/// selected day only).
nonisolated struct AgendaDay: Identifiable, Sendable {
    var day: String
    var allDay: [CalendarEvent] = []
    var overdue: [PlaneItem] = []
    var due: [PlaneItem] = []
    var timed: [CalendarEvent] = []
    var done: [PlaneItem] = []

    var id: String { day }
    var isEmpty: Bool { allDay.isEmpty && overdue.isEmpty && due.isEmpty && timed.isEmpty && done.isEmpty }
    /// Something still to do or attend, which is what earns a later day a place in the list.
    var hasPlans: Bool { !(allDay.isEmpty && overdue.isEmpty && due.isEmpty && timed.isEmpty) }
}

enum Agenda {
    static func day(
        _ day: String, today: String, selected: String, events: CalendarModel, plane: PlaneModel,
        now: Date = .now, calendar: Calendar = .current
    ) -> AgendaDay {
        let all = events.events(onDay: day)
        return AgendaDay(
            day: day,
            allDay: all.filter(\.allDay),
            overdue: day == today ? PlaneAgenda.groups(plane.items, now: now, calendar: calendar)[.overdue] ?? [] : [],
            due: plane.due(onDay: day),
            timed: all.filter { !$0.allDay },
            done: day == selected ? plane.finished(onDay: day, calendar: calendar) : []
        )
    }

    /// The selected day, then the days after it that hold anything, out of the next three
    /// weeks, as btd's day list does.
    static func list(
        from selected: String, today: String, events: CalendarModel, plane: PlaneModel,
        days: Int = 21, now: Date = .now, calendar: Calendar = .current
    ) -> [AgendaDay] {
        CalendarDays.range(from: selected, count: days).enumerated().compactMap { index, key in
            let value = day(key, today: today, selected: selected, events: events, plane: plane, now: now, calendar: calendar)
            return index == 0 || value.hasPlans ? value : nil
        }
    }

    /// The next timed event today that hasn't ended, for "in 1 h 57 min".
    static func next(after now: Date, events: CalendarModel, calendar: Calendar = .current) -> CalendarEvent? {
        events.events(onDay: DayKey.string(for: now, calendar: calendar))
            .filter { !$0.allDay && ($0.endDate ?? .distantPast) > now }
            .min { ($0.startDate ?? .distantFuture) < ($1.startDate ?? .distantFuture) }
    }
}

nonisolated enum CalendarText {
    /// "53m", "1h 41m", "2h", as btd writes screen time.
    static func duration(_ seconds: Double) -> String {
        let minutes = Int((seconds / 60).rounded())
        if minutes < 60 { return "\(minutes)m" }
        return "\(minutes / 60)h" + (minutes % 60 > 0 ? " \(minutes % 60)m" : "")
    }

    /// "in 1 h 57 min", "in 5 min", "now".
    static func countdown(to start: Date, now: Date) -> String {
        let minutes = Int((start.timeIntervalSince(now) / 60).rounded(.up))
        if minutes <= 0 { return "now" }
        if minutes < 60 { return "in \(minutes) min" }
        let hours = minutes / 60, rest = minutes % 60
        return rest == 0 ? "in \(hours) h" : "in \(hours) h \(rest) min"
    }

    static func time(_ date: Date) -> String {
        date.formatted(.dateTime.hour().minute())
    }

    /// "9:00 AM – 10:15 AM", or "All day".
    static func range(_ event: CalendarEvent) -> String {
        guard !event.allDay, let start = event.startDate, let end = event.endDate else { return "All day" }
        return "\(time(start)) – \(time(end))"
    }

    /// The brief's weather glyph as an SF Symbol, as btd's apps draw it.
    static func weatherSymbol(_ glyph: String) -> String {
        switch glyph {
        case "sun": "sun.max.fill"
        case "partly": "cloud.sun.fill"
        case "cloud": "cloud.fill"
        case "rain": "cloud.rain.fill"
        case "storm": "cloud.bolt.rain.fill"
        case "snow": "cloud.snow.fill"
        case "fog": "cloud.fog.fill"
        default: "thermometer.medium"
        }
    }

    /// A screen time category's name, as btd names it (shared/lib/screenTime.ts).
    static func categoryName(_ id: String) -> String {
        switch id {
        case "code": "Code"
        case "writing": "Writing & docs"
        case "design": "Design & media"
        case "research": "Reading & research"
        case "communication": "Communication & planning"
        case "browsing": "Browsing"
        case "leisure": "Social & entertainment"
        case "utilities": "Utilities"
        default: "Other"
        }
    }

    /// A screen time category's colour, as btd draws it (web/src/ui/screen/colors.ts).
    static func categoryColor(_ id: String) -> String {
        switch id {
        case "code": "#0072f5"
        case "writing": "#e5484d"
        case "design": "#12a594"
        case "research": "#ffb224"
        case "communication": "#ea3e83"
        case "browsing": "#45a557"
        case "leisure": "#8e4ec6"
        case "utilities": "#a1a1a1"
        default: "#454545"
        }
    }
}

/// Which day and view the calendar shows.
@Observable
final class CalendarBrowser {
    var mode: CalendarMode = .week
    /// The day the views turn around.
    var anchor = CalendarDays.today()
    /// The day the list starts at and the mini month marks.
    var selected = CalendarDays.today()
    /// The event whose details show beside the full calendar.
    var event: CalendarEvent?

    func select(_ day: String) {
        selected = day
        anchor = day
    }

    func today() {
        select(CalendarDays.today())
        event = nil
    }

    func step(_ direction: Int) {
        anchor = CalendarDays.step(mode, anchor: anchor, direction: direction)
        let visible = CalendarDays.visible(mode, anchor: anchor, firstDay: CalendarDays.firstDay())
        if !visible.contains(selected) {
            let today = CalendarDays.today()
            selected = visible.contains(today) ? today : mode == .month ? CalendarDays.month(of: anchor) + "-01" : visible.first ?? anchor
        }
    }

    /// Back to today, as the notch opens fresh.
    func reset() {
        let today = CalendarDays.today()
        anchor = today
        selected = today
        event = nil
    }
}
