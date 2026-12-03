import AppKit
import BtdKit
import SwiftUI

extension Color {
    /// A #rrggbb colour from btd: a Google calendar's, a screen time category's.
    init(hex: String) {
        let value = UInt32(hex.trimmingCharacters(in: CharacterSet(charactersIn: "#")), radix: 16) ?? 0x8A8F98
        self.init(red: Double((value >> 16) & 255) / 255, green: Double((value >> 8) & 255) / 255, blue: Double(value & 255) / 255)
    }

    /// btd's accent, for today.
    static let calendarAccent = Color(red: 0.36, green: 0.62, blue: 1)
    static let calendarNow = Color(red: 0.91, green: 0.28, blue: 0.3)
}

enum CalendarStyle {
    static let secondary = Color.white.opacity(0.55)
    static let tertiary = Color.white.opacity(0.35)
    static let line = Color.white.opacity(0.08)

    /// The ring's colour: red overdue, orange due today, yellow due within two days.
    static func urgency(_ value: Int) -> Color {
        switch value {
        case 3: Color(red: 0.9, green: 0.28, blue: 0.3)
        case 2: Color(red: 0.97, green: 0.55, blue: 0.22)
        case 1: Color(red: 0.95, green: 0.78, blue: 0.3)
        default: Color.white.opacity(0.45)
        }
    }

    static func open(_ url: URL?) {
        if let url { NSWorkspace.shared.open(url) }
    }

    static func dayTitle(_ day: String, today: String) -> String {
        if day == today { return "Today" }
        if day == CalendarDays.add(today, 1) { return "Tomorrow" }
        if day == CalendarDays.add(today, -1) { return "Yesterday" }
        return CalendarDays.date(day)?.formatted(.dateTime.weekday(.wide)) ?? day
    }

    static func shortDate(_ day: String) -> String {
        CalendarDays.date(day)?.formatted(.dateTime.month(.abbreviated).day()) ?? day
    }
}

/// The ring beside a work item: marks it done, or reopens a finished one. It turns at
/// once and goes back if btd refuses.
struct ItemRing: View {
    var item: PlaneItem
    var size: CGFloat = 14
    let calendar: BtdCalendar
    @State private var pending: Bool?

    var body: some View {
        let done = pending ?? !item.isOpen
        Button {
            pending = !done
            Task {
                await calendar.toggle(item)
                pending = nil
            }
        } label: {
            ZStack {
                if done {
                    Image(systemName: "checkmark.circle.fill")
                        .resizable()
                        .foregroundStyle(.white, Color(red: 0.27, green: 0.65, blue: 0.35))
                } else {
                    Circle()
                        .strokeBorder(CalendarStyle.urgency(item.urgency()), lineWidth: 1.5)
                    if item.state?.group == .started {
                        Circle()
                            .trim(from: 0, to: 0.5)
                            .fill(CalendarStyle.urgency(item.urgency()))
                            .rotationEffect(.degrees(90))
                            .padding(3)
                    }
                }
            }
            .frame(width: size, height: size)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(done ? "Reopen \(item.title)" : "Mark \(item.title) done")
        .help(done ? "Reopen" : "Mark done")
        .animation(Motion.standard, value: done)
    }
}

/// A work item in the list: its ring, title and key; overdue ones say when they were due.
struct ItemLine: View {
    var item: PlaneItem
    var showDue = false
    let calendar: BtdCalendar

    var body: some View {
        let done = !item.isOpen
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            ItemRing(item: item, calendar: calendar)
                .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 2.5 }
            VStack(alignment: .leading, spacing: 1) {
                Text(item.title)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(done ? CalendarStyle.secondary : .white)
                    .strikethrough(done, color: CalendarStyle.secondary)
                    .lineLimit(2)
                if showDue, let due = item.due {
                    Text("Due \(CalendarStyle.shortDate(due))")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(CalendarStyle.urgency(3).opacity(0.9))
                }
            }
            Spacer(minLength: 4)
            Text(item.identifier)
                .font(.system(size: 10, weight: .medium).monospacedDigit())
                .foregroundStyle(CalendarStyle.tertiary)
        }
        .contentShape(Rectangle())
        .onTapGesture { CalendarStyle.open(item.url) }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("item.\(item.id)")
    }
}

/// An event in the list: its calendar's colour, the time, title and place, and Join
/// while the meeting can be joined.
struct EventLine: View {
    var event: CalendarEvent
    let calendar: BtdCalendar
    var model: CalendarModel
    var onSelect: (CalendarEvent) -> Void

    var body: some View {
        TimelineView(.everyMinute) { context in
            let joinable = Meetings.joinable(event, now: context.date)
            let past = !event.allDay && (event.endDate ?? .distantFuture) < context.date
            HStack(alignment: .top, spacing: 8) {
                Circle()
                    .fill(Color(hex: model.color(of: event)))
                    .frame(width: 7, height: 7)
                    .padding(.top, event.allDay ? 4.5 : 3.5)
                VStack(alignment: .leading, spacing: 1) {
                    if !event.allDay {
                        Text(CalendarText.range(event))
                            .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                            .foregroundStyle(CalendarStyle.secondary)
                    }
                    Text(event.title)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.white)
                        .lineLimit(2)
                    if let location = event.location, !location.isEmpty {
                        Text(location)
                            .font(.system(size: 10.5))
                            .foregroundStyle(CalendarStyle.tertiary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 4)
                if joinable, let url = Meetings.url(event.meeting) {
                    Button("Join") { CalendarStyle.open(url) }
                        .buttonStyle(JoinButtonStyle())
                }
            }
            .opacity(past ? 0.55 : 1)
            .contentShape(Rectangle())
            .onTapGesture { onSelect(event) }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("\(event.title), \(CalendarText.range(event))")
            .accessibilityAddTraits(.isButton)
        }
    }
}

struct JoinButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 10.5, weight: .semibold))
            .foregroundStyle(.black)
            .padding(.horizontal, 9)
            .padding(.vertical, 3)
            .background(Capsule().fill(Color(red: 0.38, green: 0.78, blue: 0.45)))
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}

/// A day's weather from the morning brief: its glyph and high.
struct WeatherBadge: View {
    var day: BriefDay?

    var body: some View {
        if let day {
            HStack(spacing: 3) {
                Image(systemName: CalendarText.weatherSymbol(day.weather.glyph))
                    .symbolRenderingMode(.multicolor)
                Text("\(day.weather.high)°")
                    .monospacedDigit()
            }
            .font(.system(size: 10.5, weight: .medium))
            .foregroundStyle(day.forecast ? CalendarStyle.tertiary : CalendarStyle.secondary)
            .help(day.weather.headline)
        }
    }
}

/// The selected day and the days after it that hold anything, as btd's day list shows them.
struct AgendaList: View {
    let calendar: BtdCalendar
    var model: CalendarModel
    var selected: String
    var days = 21
    var onSelect: (CalendarEvent) -> Void

    var body: some View {
        TimelineView(.everyMinute) { context in
            let today = DayKey.string(for: context.date)
            let list = Agenda.list(from: selected, today: today, events: model, plane: calendar.plane, days: days, now: context.date)
            LazyVStack(alignment: .leading, spacing: 14) {
                ForEach(list) { day in
                    section(day, today: today)
                }
                if let error = calendar.plane.error ?? model.error {
                    Text(error)
                        .font(.system(size: 10.5))
                        .foregroundStyle(CalendarStyle.tertiary)
                }
            }
        }
    }

    private func section(_ day: AgendaDay, today: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(CalendarStyle.dayTitle(day.day, today: today))
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(day.day == today ? Color.calendarAccent : CalendarStyle.secondary)
                Text(CalendarStyle.shortDate(day.day))
                    .font(.system(size: 11))
                    .foregroundStyle(CalendarStyle.tertiary)
                Spacer()
                WeatherBadge(day: model.briefDays[day.day])
            }
            ForEach(day.allDay) { EventLine(event: $0, calendar: calendar, model: model, onSelect: onSelect) }
            ForEach(day.overdue) { ItemLine(item: $0, showDue: true, calendar: calendar) }
            ForEach(day.due) { ItemLine(item: $0, calendar: calendar) }
            ForEach(day.timed) { EventLine(event: $0, calendar: calendar, model: model, onSelect: onSelect) }
            ForEach(day.done) { ItemLine(item: $0, calendar: calendar) }
            if day.isEmpty {
                Text("Nothing planned")
                    .font(.system(size: 11))
                    .foregroundStyle(CalendarStyle.tertiary)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("agenda.\(day.day)")
    }
}

/// The calendar before it's connected: what it needs, and where to give it.
struct CalendarConnectPrompt: View {
    var openSettings: () -> Void

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: "calendar.badge.plus")
                .font(.system(size: 24, weight: .medium))
                .foregroundStyle(CalendarStyle.secondary)
            Text("Connect btd to see your work items and calendar")
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(.white)
            Button("Open Calendar Settings", action: openSettings)
                .buttonStyle(.borderless)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(Color.calendarAccent)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
