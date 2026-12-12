import BtdKit
import SwiftUI

/// The calendar tab: the week around the selected day with its weather and what's next,
/// beside btd's day list of events and work items. Clicking the calendar button again
/// opens the full calendar.
struct CalendarPanelView: View {
    let model: NotchModel

    var body: some View {
        let calendar = model.calendar
        if calendar.isConnected {
            HStack(alignment: .top, spacing: 18) {
                WeekColumn(calendar: calendar, openFull: openFull)
                    .frame(width: 176)
                ScrollView(.vertical, showsIndicators: false) {
                    AgendaList(calendar: calendar, model: calendar.feed, selected: calendar.browser.selected, days: 14) { event in
                        calendar.browser.select(DayKey.string(for: event.startDate ?? .now))
                        calendar.browser.event = event
                        openFull()
                    }
                    .padding(.bottom, 18)
                }
                .mask {
                    VStack(spacing: 0) {
                        Color.black
                        LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom)
                            .frame(height: 18)
                    }
                }
                .accessibilityIdentifier("calendar.list")
            }
            .task { await calendar.refresh() }
        } else {
            CalendarConnectPrompt { model.openSettingsPane(.calendar) }
        }
    }

    private func openFull() {
        model.tab = .fullCalendar
    }
}

/// The selected week: the month, the days with dots where something is planned, the
/// selected day's weather and the next event today.
private struct WeekColumn: View {
    let calendar: BtdCalendar
    var openFull: () -> Void

    var body: some View {
        let browser = calendar.browser
        let today = CalendarDays.today()
        let week = CalendarDays.range(from: CalendarDays.startOfWeek(browser.selected, firstDay: CalendarDays.firstDay()), count: 7)
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 2) {
                Text(CalendarDays.date(browser.selected)?.formatted(.dateTime.month(.wide).year()) ?? "")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(.white)
                Spacer()
                StripButton(symbol: "chevron.left", label: "Previous week") { browser.select(CalendarDays.add(browser.selected, -7)) }
                StripButton(symbol: "chevron.right", label: "Next week") { browser.select(CalendarDays.add(browser.selected, 7)) }
            }
            HStack(spacing: 0) {
                ForEach(week, id: \.self) { day in
                    DayButton(
                        day: day, isToday: day == today, isSelected: day == browser.selected,
                        isBusy: !calendar.feed.events(onDay: day).isEmpty || !calendar.plane.due(onDay: day).isEmpty
                    ) { browser.select(day) }
                    .frame(maxWidth: .infinity)
                }
            }
            NextUp(calendar: calendar)
            Spacer(minLength: 0)
            HStack(spacing: 12) {
                Button(action: openFull) {
                    Label("Full calendar", systemImage: "arrow.up.left.and.arrow.down.right")
                }
                .accessibilityLabel("Full calendar")
                if browser.selected != today {
                    Button("Today") { browser.today() }
                }
            }
            .buttonStyle(.plain)
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(CalendarStyle.secondary)
        }
    }
}

private struct StripButton: View {
    var symbol: String
    var label: String
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(CalendarStyle.secondary)
                .frame(width: 20, height: 20)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

private struct DayButton: View {
    var day: String
    var isToday: Bool
    var isSelected: Bool
    var isBusy: Bool
    var action: () -> Void

    var body: some View {
        let date = CalendarDays.date(day)
        Button(action: action) {
            VStack(spacing: 3) {
                Text(date?.formatted(.dateTime.weekday(.narrow)) ?? "")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(CalendarStyle.tertiary)
                Text(date?.formatted(.dateTime.day()) ?? "")
                    .font(.system(size: 12, weight: .semibold).monospacedDigit())
                    .foregroundStyle(isSelected ? .black : isToday ? Color.calendarAccent : .white)
                    .frame(width: 22, height: 22)
                    .background(Circle().fill(isSelected ? (isToday ? Color.calendarAccent : .white) : .clear))
                Circle()
                    .fill(isBusy ? CalendarStyle.secondary : .clear)
                    .frame(width: 3.5, height: 3.5)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(date?.formatted(date: .complete, time: .omitted) ?? day)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// Today's weather and the next event, "7:00 PM NRP, in 1 h 57 min".
private struct NextUp: View {
    let calendar: BtdCalendar

    var body: some View {
        TimelineView(.everyMinute) { context in
            let selected = calendar.browser.selected
            let today = DayKey.string(for: context.date)
            VStack(alignment: .leading, spacing: 6) {
                if let brief = calendar.feed.briefDays[selected] {
                    HStack(spacing: 5) {
                        Image(systemName: CalendarText.weatherSymbol(brief.weather.glyph))
                            .symbolRenderingMode(.multicolor)
                        Text("\(brief.weather.high)° · \(brief.weather.headline)")
                            .lineLimit(1)
                    }
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(CalendarStyle.secondary)
                }
                if selected == today, let next = Agenda.next(after: context.date, events: calendar.feed), let start = next.startDate {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 5) {
                            Circle().fill(Color(hex: calendar.feed.color(of: next))).frame(width: 6, height: 6)
                            Text(start <= context.date ? "Now" : CalendarText.countdown(to: start, now: context.date).capitalizedFirst)
                                .foregroundStyle(Color.calendarAccent)
                        }
                        .font(.system(size: 10.5, weight: .semibold))
                        Text(next.title)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                        Text(CalendarText.range(next))
                            .font(.system(size: 10.5).monospacedDigit())
                            .foregroundStyle(CalendarStyle.secondary)
                    }
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.white.opacity(0.07)))
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("calendar.next")
                }
            }
        }
    }
}

extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}
