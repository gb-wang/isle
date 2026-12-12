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
    static let calendarAccent = Color(red: 0x52 / 255, green: 0xA8 / 255, blue: 1)
    static let calendarNow = Color(red: 0.91, green: 0.28, blue: 0.3)
}

/// Geist's dark theme as SwiftUI values: the gray steps by role (100–300 fills,
/// 400–600 borders, 900 secondary text, 1000 primary text) and its Label/Copy/Heading
/// type styles. Text uses SF Pro (Geist Sans isn't installed); figures and keys use
/// SF Mono's tabular digits in place of Geist Mono.
enum Geist {
    static let gray100 = Color(white: 0x1A / 255)
    static let gray200 = Color(white: 0x1F / 255)
    static let gray300 = Color(white: 0x29 / 255)
    static let gray400 = Color(white: 0x2E / 255)
    static let gray700 = Color(white: 0x6E / 255)
    static let gray900 = Color(white: 0xA1 / 255)
    static let gray1000 = Color(white: 0xED / 255)

    /// Heading 14: section titles.
    static let heading14 = Font.system(size: 14, weight: .semibold)
    /// Label 14 (Strong): a row's title.
    static let label14 = Font.system(size: 14, weight: .medium)
    /// Label 13: the line under a label; tabular for numbers.
    static let label13 = Font.system(size: 13).monospacedDigit()
    static let label13Mono = Font.system(size: 12, weight: .medium, design: .monospaced)
    /// Label 12: tertiary text in busy views.
    static let label12 = Font.system(size: 12)
}

enum CalendarStyle {
    static let secondary = Geist.gray900
    static let tertiary = Geist.gray700
    /// Grid and divider lines: quieter than Geist's border gray, since a calendar draws many.
    static let line = Color.white.opacity(0.055)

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

/// One line of the day list, laid out after Geist's list rows: a fixed marker column,
/// a Label 14 title over a Label 13 detail line, and a quiet gray hover fill.
struct AgendaRow<Marker: View, Detail: View, Trailing: View>: View {
    var title: String
    var done = false
    @ViewBuilder var marker: Marker
    @ViewBuilder var detail: Detail
    @ViewBuilder var trailing: Trailing
    @State private var hovering = false

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            marker
                .frame(width: 16)
                .frame(maxHeight: .infinity, alignment: .top)
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(Geist.label14)
                    .foregroundStyle(done ? Geist.gray900 : Geist.gray1000)
                    .strikethrough(done, color: Geist.gray900)
                    .lineLimit(2)
                HStack(spacing: 6) { detail }
                    .font(Geist.label13)
                    .foregroundStyle(Geist.gray900)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            trailing
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(hovering ? Geist.gray200 : .clear)
        )
        .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        .onHover { hovering = $0 }
    }
}

/// A work item in the list: its ring and title, its key and, when overdue, when it was due.
struct ItemLine: View {
    var item: PlaneItem
    var showDue = false
    let calendar: BtdCalendar

    var body: some View {
        AgendaRow(title: item.title, done: !item.isOpen) {
            ItemRing(item: item, size: 15, calendar: calendar)
                .padding(.top, 2)
        } detail: {
            Text(item.identifier)
                .font(Geist.label13Mono)
                .fixedSize()
            if showDue, let due = item.due {
                Text("·").foregroundStyle(Geist.gray700)
                Text("Due \(CalendarStyle.shortDate(due))")
                    .foregroundStyle(CalendarStyle.urgency(3))
            }
        } trailing: {
            EmptyView()
        }
        .onTapGesture { CalendarStyle.open(item.url) }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("item.\(item.id)")
    }
}

/// An event in the list: a bar in its calendar's colour, the title, the time and place,
/// and Join while the meeting can be joined.
struct EventLine: View {
    var event: CalendarEvent
    let calendar: BtdCalendar
    var model: CalendarModel
    var onSelect: (CalendarEvent) -> Void

    var body: some View {
        TimelineView(.everyMinute) { context in
            let joinable = Meetings.joinable(event, now: context.date)
            let past = !event.allDay && (event.endDate ?? .distantFuture) < context.date
            AgendaRow(title: event.title) {
                Capsule()
                    .fill(Color(hex: model.color(of: event)))
                    .frame(width: 3)
                    .frame(maxHeight: .infinity)
                    .padding(.vertical, 1)
            } detail: {
                Text(event.allDay ? "All day" : CalendarText.range(event))
                    .monospacedDigit()
                    .fixedSize()
                if let location = event.location, !location.isEmpty {
                    Text("·").foregroundStyle(Geist.gray700)
                    Text(location)
                }
            } trailing: {
                if joinable, let url = Meetings.url(event.meeting) {
                    Button("Join") { CalendarStyle.open(url) }
                        .buttonStyle(JoinButtonStyle())
                }
            }
            .opacity(past ? 0.5 : 1)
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
            .font(Geist.label13)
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
            LazyVStack(alignment: .leading, spacing: 0, pinnedViews: .sectionHeaders) {
                ForEach(Array(list.enumerated()), id: \.element.id) { index, day in
                    section(day, today: today, first: index == 0)
                }
                if let error = calendar.plane.error ?? model.error {
                    Text(error)
                        .font(Geist.label12)
                        .foregroundStyle(Geist.gray900)
                        .padding(.horizontal, 8)
                        .padding(.top, 12)
                }
            }
        }
    }

    private func section(_ day: AgendaDay, today: String, first: Bool) -> some View {
        Section {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(day.allDay) { EventLine(event: $0, calendar: calendar, model: model, onSelect: onSelect) }
                ForEach(day.overdue) { ItemLine(item: $0, showDue: true, calendar: calendar) }
                ForEach(day.due) { ItemLine(item: $0, calendar: calendar) }
                ForEach(day.timed) { EventLine(event: $0, calendar: calendar, model: model, onSelect: onSelect) }
                ForEach(day.done) { ItemLine(item: $0, calendar: calendar) }
                if day.isEmpty {
                    Text("Nothing planned")
                        .font(Geist.label13)
                        .foregroundStyle(Geist.gray900)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 6)
                }
            }
            .padding(.bottom, 16)
        } header: {
            VStack(spacing: 0) {
                if !first {
                    Rectangle().fill(Geist.gray400).frame(height: 1)
                }
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(CalendarStyle.dayTitle(day.day, today: today))
                        .font(Geist.heading14)
                        .foregroundStyle(day.day == today ? Color.calendarAccent : Geist.gray1000)
                    Text(CalendarStyle.shortDate(day.day))
                        .font(Geist.label13)
                        .foregroundStyle(Geist.gray900)
                    Spacer()
                    WeatherBadge(day: model.briefDays[day.day])
                }
                .padding(.horizontal, 8)
                .padding(.top, first ? 0 : 12)
                .padding(.bottom, 8)
            }
            .background(Color.black)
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
