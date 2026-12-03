import BtdKit
import SwiftUI

/// The full calendar, as btd's web calendar draws it: Day, 5 Days, Week and Month, a
/// mini month and the selected day's summary and list beside it.
struct FullCalendarView: View {
    let model: NotchModel

    var body: some View {
        let calendar = model.calendar
        let browser = calendar.browser
        let days = CalendarDays.visible(browser.mode, anchor: browser.anchor, firstDay: CalendarDays.firstDay())
        if calendar.isConnected {
            VStack(spacing: 0) {
                CalendarToolbar(calendar: calendar, days: days)
                    .padding(.bottom, 14)
                HStack(spacing: 0) {
                    CalendarSidebar(calendar: calendar)
                        .frame(width: 232)
                        .padding(.trailing, 18)
                    Rectangle().fill(CalendarStyle.line).frame(width: 1)
                        .padding(.trailing, 6)
                    Group {
                        if browser.mode == .month {
                            MonthGrid(calendar: calendar, days: days)
                        } else {
                            TimeGrid(calendar: calendar, days: days)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .task(id: days) { await calendar.show(days: days) }
            .task { await calendar.refresh() }
        } else {
            CalendarConnectPrompt { model.openSettingsPane(.calendar) }
        }
    }
}

// MARK: - Toolbar

private struct CalendarToolbar: View {
    let calendar: BtdCalendar
    var days: [String]

    var body: some View {
        let browser = calendar.browser
        HStack(spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("Calendar")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white)
                Text("/")
                    .foregroundStyle(CalendarStyle.tertiary)
                Text(title)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(CalendarStyle.secondary)
                    .accessibilityIdentifier("calendar.range")
            }
            Spacer()
            if calendar.plane.loading || calendar.grid.loading {
                ProgressView().controlSize(.mini).tint(.white)
            }
            ToolbarButton(title: "Today") { browser.today() }
            ToolbarButton(symbol: "chevron.left", label: "Previous \(browser.mode.unit)") { browser.step(-1) }
                .accessibilityIdentifier("toolbar.previous")
            ToolbarButton(symbol: "chevron.right", label: "Next \(browser.mode.unit)") { browser.step(1) }
                .accessibilityIdentifier("toolbar.next")
            ModeSwitch(browser: browser)
            if let url = calendar.webURL {
                ToolbarButton(title: "Open btd") { CalendarStyle.open(url) }
            }
        }
        .frame(height: 30)
    }

    private var title: String {
        guard let first = days.first.flatMap({ CalendarDays.date($0) }), let last = days.last.flatMap({ CalendarDays.date($0) }) else { return "" }
        switch calendar.browser.mode {
        case .day:
            return first.formatted(.dateTime.weekday(.wide).month(.wide).day().year())
        case .month:
            return CalendarDays.date(CalendarDays.month(of: calendar.browser.anchor) + "-01")?.formatted(.dateTime.month(.wide).year()) ?? ""
        case .week, .fiveDay:
            let sameYear = Calendar.current.component(.year, from: first) == Calendar.current.component(.year, from: last)
            let start = sameYear ? first.formatted(.dateTime.month(.abbreviated).day()) : first.formatted(.dateTime.month(.abbreviated).day().year())
            return "\(start) – \(last.formatted(.dateTime.month(.abbreviated).day().year()))"
        }
    }
}

private struct ToolbarButton: View {
    var title: String?
    var symbol: String?
    var label: String?
    var action: () -> Void

    init(title: String, action: @escaping () -> Void) {
        self.title = title
        self.action = action
    }

    init(symbol: String, label: String, action: @escaping () -> Void) {
        self.symbol = symbol
        self.label = label
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Group {
                if let symbol {
                    Image(systemName: symbol).font(.system(size: 11, weight: .bold))
                } else if let title {
                    Text(title).font(.system(size: 12, weight: .medium))
                }
            }
            .foregroundStyle(.white.opacity(0.9))
            .padding(.horizontal, symbol == nil ? 11 : 0)
            .frame(minWidth: 28, minHeight: 26)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(.white.opacity(0.08)))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle())
        .accessibilityLabel(label ?? title ?? "")
    }
}

/// Day, 5 Days, Week, Month.
private struct ModeSwitch: View {
    @Bindable var browser: CalendarBrowser

    var body: some View {
        HStack(spacing: 2) {
            ForEach(CalendarMode.allCases) { mode in
                let selected = browser.mode == mode
                Button {
                    browser.mode = mode
                } label: {
                    Text(mode.label)
                        .font(.system(size: 11.5, weight: selected ? .semibold : .medium))
                        .foregroundStyle(selected ? .white : CalendarStyle.secondary)
                        .padding(.horizontal, 10)
                        .frame(height: 22)
                        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(selected ? .white.opacity(0.16) : .clear))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(mode.label)
                .accessibilityAddTraits(selected ? .isSelected : [])
                .accessibilityIdentifier("mode.\(mode.rawValue)")
            }
        }
        .padding(2)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(.white.opacity(0.06)))
    }
}

// MARK: - Sidebar

private struct CalendarSidebar: View {
    let calendar: BtdCalendar

    var body: some View {
        let browser = calendar.browser
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 14) {
                MiniMonth(calendar: calendar)
                if let event = browser.event {
                    EventCard(event: event, calendar: calendar) { browser.event = nil }
                }
                DaySummary(calendar: calendar, day: browser.selected)
                AgendaList(calendar: calendar, model: calendar.grid, selected: browser.selected, days: 7) { event in
                    browser.event = event
                }
            }
            .padding(.trailing, 14)
            .padding(.bottom, 8)
        }
    }
}

/// The month of the selected day, with dots where something is planned.
private struct MiniMonth: View {
    let calendar: BtdCalendar
    @State private var month = CalendarDays.month(of: CalendarDays.today())

    var body: some View {
        let browser = calendar.browser
        let firstDay = CalendarDays.firstDay()
        let days = CalendarDays.visible(.month, anchor: month + "-01", firstDay: firstDay)
        let today = CalendarDays.today()
        VStack(spacing: 6) {
            HStack {
                Text(CalendarDays.date(month + "-01")?.formatted(.dateTime.month(.wide).year()) ?? month)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(.white)
                    .accessibilityIdentifier("calendar.month")
                Spacer()
                miniButton("chevron.left", "Previous month") { month = CalendarDays.month(of: CalendarDays.step(.month, anchor: month + "-01", direction: -1)) }
                miniButton("chevron.right", "Next month") { month = CalendarDays.month(of: CalendarDays.step(.month, anchor: month + "-01", direction: 1)) }
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: 7), spacing: 2) {
                // Ids of their own: the first week's days come again below.
                ForEach(Array(days.prefix(7).enumerated()), id: \.offset) { _, day in
                    Text(CalendarDays.date(day)?.formatted(.dateTime.weekday(.short)) ?? "")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(CalendarStyle.tertiary)
                        .frame(height: 16)
                }
                ForEach(days, id: \.self) { day in
                    let selected = day == browser.selected
                    let busy = !calendar.grid.events(onDay: day).isEmpty || !calendar.plane.due(onDay: day).isEmpty
                    Button { browser.select(day) } label: {
                        VStack(spacing: 1) {
                            Text(CalendarDays.date(day)?.formatted(.dateTime.day()) ?? "")
                                .font(.system(size: 11, weight: selected || day == today ? .semibold : .regular).monospacedDigit())
                                .foregroundStyle(selected ? .black : day == today ? Color.calendarAccent : CalendarDays.month(of: day) == month ? .white : CalendarStyle.tertiary)
                                .frame(width: 22, height: 20)
                                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(selected ? .white : .clear))
                            Circle().fill(busy ? CalendarStyle.tertiary : .clear).frame(width: 3, height: 3)
                        }
                        .frame(maxWidth: .infinity)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(CalendarDays.date(day)?.formatted(date: .complete, time: .omitted) ?? day)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
        }
        .onAppear { month = CalendarDays.month(of: browser.selected) }
        .onChange(of: browser.selected) { _, day in month = CalendarDays.month(of: day) }
    }

    private func miniButton(_ symbol: String, _ label: String, action: @escaping () -> Void) -> some View {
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

/// The day's weather and screen time: the total, one bar of categories and the three
/// largest by name, as btd's calendar shows them.
private struct DaySummary: View {
    let calendar: BtdCalendar
    var day: String

    var body: some View {
        let model = calendar.grid
        let brief = model.briefDays[day]
        let screen = model.screen[day]
        if brief != nil || (screen?.total ?? 0) > 0 {
            VStack(alignment: .leading, spacing: 8) {
                if let brief {
                    HStack(spacing: 5) {
                        Image(systemName: CalendarText.weatherSymbol(brief.weather.glyph)).symbolRenderingMode(.multicolor)
                        Text("\(brief.weather.high)° · \(brief.weather.headline)")
                    }
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(CalendarStyle.secondary)
                }
                if let screen, screen.total > 0 {
                    let categories = screen.categories.filter { $0.value > 0 }.sorted { $0.value > $1.value }
                    let top = Array(categories.prefix(3))
                    let rest = categories.dropFirst(3).reduce(0) { $0 + $1.value }
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text("Screen time").font(.system(size: 11)).foregroundStyle(CalendarStyle.secondary)
                            Text(CalendarText.duration(screen.total)).font(.system(size: 12.5, weight: .semibold).monospacedDigit())
                            Spacer()
                            if let score = model.scores[day] {
                                Text("Score \(score)").font(.system(size: 10.5, weight: .medium).monospacedDigit())
                                    .foregroundStyle(score >= 70 ? .green : score >= 45 ? .yellow : .orange)
                            }
                        }
                        GeometryReader { proxy in
                            HStack(spacing: 2) {
                                ForEach(categories, id: \.key) { category in
                                    Capsule().fill(Color(hex: CalendarText.categoryColor(category.key)))
                                        .frame(width: max(2, (proxy.size.width - CGFloat(categories.count) * 2) * category.value / screen.total))
                                }
                            }
                        }
                        .frame(height: 5)
                        ForEach(top, id: \.key) { category in
                            categoryRow(CalendarText.categoryName(category.key), CalendarText.categoryColor(category.key), category.value)
                        }
                        if rest > 0 { categoryRow("Other", nil, rest) }
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("Screen time \(CalendarText.duration(screen.total))")
                }
            }
        }
    }

    private func categoryRow(_ name: String, _ color: String?, _ seconds: Double) -> some View {
        HStack(spacing: 7) {
            if let color {
                Circle().fill(Color(hex: color)).frame(width: 7, height: 7)
            } else {
                Circle().strokeBorder(CalendarStyle.secondary, lineWidth: 1).frame(width: 7, height: 7)
            }
            Text(name).foregroundStyle(CalendarStyle.secondary).lineLimit(1)
            Spacer()
            Text(CalendarText.duration(seconds)).foregroundStyle(CalendarStyle.tertiary).monospacedDigit()
        }
        .font(.system(size: 11))
    }
}

/// An event's details beside the calendar: when, where, which calendar, and Join.
private struct EventCard: View {
    var event: CalendarEvent
    let calendar: BtdCalendar
    var close: () -> Void

    var body: some View {
        let model = calendar.grid
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top) {
                RoundedRectangle(cornerRadius: 2).fill(Color(hex: model.color(of: event))).frame(width: 4, height: 16)
                Text(event.title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(3)
                Spacer(minLength: 4)
                Button(action: close) {
                    Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).foregroundStyle(CalendarStyle.secondary)
                        .frame(width: 18, height: 18).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Close event")
            }
            Text(when)
                .font(.system(size: 11, weight: .medium).monospacedDigit())
                .foregroundStyle(CalendarStyle.secondary)
            if let location = event.location, !location.isEmpty {
                Label(location, systemImage: "mappin.and.ellipse").font(.system(size: 11)).foregroundStyle(CalendarStyle.secondary)
            }
            if let source = model.sources[event.calendarId] {
                Label(source.name, systemImage: "calendar").font(.system(size: 11)).foregroundStyle(CalendarStyle.tertiary)
            }
            if let description = event.description, !description.isEmpty {
                Text(description).font(.system(size: 11)).foregroundStyle(CalendarStyle.tertiary).lineLimit(4)
            }
            HStack(spacing: 10) {
                if let url = Meetings.url(event.meeting) {
                    Button("Join") { CalendarStyle.open(url) }.buttonStyle(JoinButtonStyle())
                }
                if let url = Meetings.url(event.link) {
                    Button("Open in Google Calendar") { CalendarStyle.open(url) }
                        .buttonStyle(.plain)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Color.calendarAccent)
                }
            }
            .padding(.top, 2)
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.white.opacity(0.07)))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("calendar.event")
    }

    private var when: String {
        guard let start = event.startDate else { return "" }
        let day = start.formatted(.dateTime.weekday(.wide).month(.abbreviated).day())
        return event.allDay ? "\(day) · All day" : "\(day) · \(CalendarText.range(event))"
    }
}

// MARK: - Day, 5 Days and Week

/// An hour grid: the days across, all-day events and work items above, timed events as
/// blocks that share the width where they overlap, and a line at now.
private struct TimeGrid: View {
    let calendar: BtdCalendar
    var days: [String]

    static let hourHeight: CGFloat = 44
    static let gutter: CGFloat = 52

    var body: some View {
        let model = calendar.grid
        let today = CalendarDays.today()
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                Color.clear.frame(width: Self.gutter)
                ForEach(days, id: \.self) { day in
                    DayHeader(day: day, today: today, weather: model.briefDays[day]) {
                        calendar.browser.select(day)
                        calendar.browser.mode = .day
                    }
                    .frame(maxWidth: .infinity)
                    .background(day == today ? Color.white.opacity(0.04) : .clear)
                }
            }
            .frame(height: 34)
            HStack(alignment: .top, spacing: 0) {
                Text("all day")
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(CalendarStyle.tertiary)
                    .frame(width: Self.gutter - 6, alignment: .trailing)
                    .padding(.trailing, 6)
                    .padding(.top, 3)
                ForEach(days, id: \.self) { day in
                    AllDayCell(calendar: calendar, day: day, today: today)
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                        .background(day == today ? Color.white.opacity(0.04) : .clear)
                }
            }
            .frame(minHeight: 26, maxHeight: 86, alignment: .top)
            .fixedSize(horizontal: false, vertical: true)
            Rectangle().fill(CalendarStyle.line).frame(height: 1)
            ScrollViewReader { proxy in
                ScrollView(.vertical, showsIndicators: false) {
                    ZStack(alignment: .topLeading) {
                        HourLines()
                        HStack(spacing: 0) {
                            Color.clear.frame(width: Self.gutter)
                            ForEach(days, id: \.self) { day in
                                DayColumn(calendar: calendar, day: day, isToday: day == today)
                                    .frame(maxWidth: .infinity)
                            }
                        }
                        if days.contains(today) {
                            NowLine(days: days, today: today)
                        }
                    }
                    .frame(height: 24 * Self.hourHeight)
                }
                .onAppear { proxy.scrollTo(firstHour(today: today), anchor: .top) }
                .onChange(of: days) { proxy.scrollTo(firstHour(today: today), anchor: .top) }
            }
        }
    }

    /// Where the grid opens: two hours before now on today, else before the first event, else 8 AM.
    private func firstHour(today: String) -> Int {
        if days.contains(today) {
            return max(0, min(Calendar.current.component(.hour, from: .now) - 2, 16))
        }
        let first = days.flatMap { day in TimedLayout.blocks(calendar.grid.events(onDay: day), day: day) }.map(\.top).min()
        return max(0, min((first ?? 9 * 60) / 60 - 1, 16))
    }
}

private struct DayHeader: View {
    var day: String
    var today: String
    var weather: BriefDay?
    var open: () -> Void

    var body: some View {
        let date = CalendarDays.date(day)
        HStack(spacing: 5) {
            Button(action: open) {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(date?.formatted(.dateTime.weekday(.abbreviated)) ?? "")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(CalendarStyle.secondary)
                    Text(date?.formatted(.dateTime.day()) ?? "")
                        .font(.system(size: 13, weight: .semibold).monospacedDigit())
                        .foregroundStyle(day == today ? .white : .white.opacity(0.9))
                        .padding(.horizontal, day == today ? 6 : 0)
                        .background(Capsule().fill(day == today ? Color.calendarAccent : .clear).frame(height: 20))
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(date?.formatted(date: .complete, time: .omitted) ?? day)
            Spacer(minLength: 2)
            WeatherBadge(day: weather)
        }
        .padding(.horizontal, 8)
    }
}

/// All-day events, work items due and work items finished that day.
private struct AllDayCell: View {
    let calendar: BtdCalendar
    var day: String
    var today: String
    private let limit = 3

    var body: some View {
        let events = calendar.grid.events(onDay: day).filter(\.allDay)
        let due = calendar.plane.due(onDay: day)
        let done = calendar.plane.finished(onDay: day)
        let total = events.count + due.count + done.count
        VStack(alignment: .leading, spacing: 2) {
            ForEach(events.prefix(limit)) { event in
                EventChip(event: event, color: Color(hex: calendar.grid.color(of: event))) { calendar.browser.event = event }
            }
            ForEach(due.prefix(max(0, limit - events.count))) { item in
                CompactItem(item: item, calendar: calendar)
            }
            ForEach(done.prefix(max(0, limit - events.count - due.count))) { item in
                CompactItem(item: item, calendar: calendar)
            }
            if total > limit {
                Button("+\(total - limit) more") {
                    calendar.browser.select(day)
                    calendar.browser.mode = .day
                }
                .buttonStyle(.plain)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(CalendarStyle.tertiary)
            }
        }
        .padding(.horizontal, 4)
        .padding(.vertical, 3)
    }
}

private struct EventChip: View {
    var event: CalendarEvent
    var color: Color
    var select: () -> Void

    var body: some View {
        HStack(spacing: 5) {
            RoundedRectangle(cornerRadius: 1.5).fill(color).frame(width: 3)
            Text(event.title)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.white)
                .lineLimit(1)
            Spacer(minLength: 0)
        }
        .padding(.vertical, 2)
        .padding(.leading, 3)
        .frame(height: 19)
        .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(color.opacity(0.22)))
        .contentShape(Rectangle())
        .onTapGesture(perform: select)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(event.title), All day")
        .accessibilityAddTraits(.isButton)
    }
}

/// A work item in a cell: the ring and its title, struck through when finished.
private struct CompactItem: View {
    var item: PlaneItem
    let calendar: BtdCalendar

    var body: some View {
        HStack(spacing: 5) {
            ItemRing(item: item, size: 12, calendar: calendar)
            Text(item.title)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(item.isOpen ? .white : CalendarStyle.secondary)
                .strikethrough(!item.isOpen, color: CalendarStyle.secondary)
                .lineLimit(1)
            Spacer(minLength: 0)
        }
        .frame(height: 18)
        .contentShape(Rectangle())
        .onTapGesture { CalendarStyle.open(item.url) }
    }
}

private struct HourLines: View {
    var body: some View {
        VStack(spacing: 0) {
            ForEach(0..<24, id: \.self) { hour in
                HStack(alignment: .top, spacing: 0) {
                    Text(hour == 0 ? "" : label(hour))
                        .font(.system(size: 10, weight: .medium).monospacedDigit())
                        .foregroundStyle(CalendarStyle.tertiary)
                        .frame(width: TimeGrid.gutter - 8, alignment: .trailing)
                        .padding(.trailing, 8)
                        .offset(y: -6)
                    Rectangle().fill(CalendarStyle.line).frame(height: 1)
                }
                .frame(height: TimeGrid.hourHeight, alignment: .top)
                .id(hour)
            }
        }
    }

    private func label(_ hour: Int) -> String {
        let date = Calendar.current.date(bySettingHour: hour, minute: 0, second: 0, of: .now) ?? .now
        return date.formatted(.dateTime.hour())
    }
}

private struct DayColumn: View {
    let calendar: BtdCalendar
    var day: String
    var isToday: Bool

    var body: some View {
        let blocks = TimedLayout.blocks(calendar.grid.events(onDay: day), day: day)
        GeometryReader { proxy in
            let width = proxy.size.width - 6
            ZStack(alignment: .topLeading) {
                Rectangle().fill(isToday ? Color.white.opacity(0.04) : .clear)
                Rectangle().fill(CalendarStyle.line).frame(width: 1)
                ForEach(blocks, id: \.event.id) { block in
                    let columnWidth = width / CGFloat(block.columns)
                    EventBlock(block: block, color: Color(hex: calendar.grid.color(of: block.event)),
                               isSelected: calendar.browser.event?.id == block.event.id) {
                        calendar.browser.event = block.event
                    }
                    .frame(width: max(columnWidth - 2, 8),
                           height: max(CGFloat(block.height) / 60 * TimeGrid.hourHeight - 2, 16))
                    .offset(x: 3 + CGFloat(block.column) * columnWidth, y: CGFloat(block.top) / 60 * TimeGrid.hourHeight + 1)
                }
            }
        }
    }
}

private struct EventBlock: View {
    var block: TimedBlock
    var color: Color
    var isSelected: Bool
    var select: () -> Void

    var body: some View {
        let past = (block.event.endDate ?? .distantFuture) < .now
        HStack(spacing: 0) {
            Rectangle().fill(color).frame(width: 3)
            VStack(alignment: .leading, spacing: 1) {
                if let start = block.event.startDate {
                    Text(CalendarText.time(start))
                        .font(.system(size: 10, weight: .medium).monospacedDigit())
                        .foregroundStyle(CalendarStyle.secondary)
                }
                Text(block.event.title)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white)
            }
            .padding(.horizontal, 5)
            .padding(.vertical, 3)
            Spacer(minLength: 0)
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .background(color.opacity(isSelected ? 0.42 : 0.24))
        .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(isSelected ? color : .clear, lineWidth: 1))
        .opacity(past ? 0.6 : 1)
        .contentShape(Rectangle())
        .onTapGesture(perform: select)
        .help("\(block.event.title)\n\(CalendarText.range(block.event))\(block.event.location.map { "\n\($0)" } ?? "")")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(block.event.title), \(CalendarText.range(block.event))")
        .accessibilityAddTraits(.isButton)
    }
}

/// The red line at now across today's column, with the time in the gutter.
private struct NowLine: View {
    var days: [String]
    var today: String

    var body: some View {
        TimelineView(.everyMinute) { context in
            let parts = Calendar.current.dateComponents([.hour, .minute], from: context.date)
            let y = CGFloat((parts.hour ?? 0) * 60 + (parts.minute ?? 0)) / 60 * TimeGrid.hourHeight
            GeometryReader { proxy in
                let column = (proxy.size.width - TimeGrid.gutter) / CGFloat(max(days.count, 1))
                let index = CGFloat(days.firstIndex(of: today) ?? 0)
                ZStack(alignment: .topLeading) {
                    Text(CalendarText.time(context.date))
                        .font(.system(size: 9.5, weight: .bold).monospacedDigit())
                        .foregroundStyle(.white)
                        .padding(.horizontal, 4)
                        .frame(height: 15)
                        .background(Capsule().fill(Color.calendarNow))
                        .frame(width: TimeGrid.gutter - 2, alignment: .trailing)
                        .offset(y: y - 7.5)
                    Rectangle().fill(Color.calendarNow)
                        .frame(width: column, height: 1.5)
                        .offset(x: TimeGrid.gutter + index * column, y: y - 0.75)
                    Circle().fill(Color.calendarNow)
                        .frame(width: 8, height: 8)
                        .offset(x: TimeGrid.gutter + index * column - 4, y: y - 4)
                }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }
}

// MARK: - Month

/// Six weeks: each day's weather, its all-day events, work items due, timed events and
/// work items finished, then "+N more".
private struct MonthGrid: View {
    let calendar: BtdCalendar
    var days: [String]

    var body: some View {
        let month = CalendarDays.month(of: calendar.browser.anchor)
        let today = CalendarDays.today()
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                ForEach(days.prefix(7), id: \.self) { day in
                    Text(CalendarDays.date(day)?.formatted(.dateTime.weekday(.abbreviated)) ?? "")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(CalendarStyle.tertiary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.leading, 8)
                }
            }
            .frame(height: 24)
            // Stacks, not a Grid: every week gets the same height whatever it holds.
            VStack(spacing: 0) {
                ForEach(0..<(days.count / 7), id: \.self) { week in
                    HStack(spacing: 0) {
                        ForEach(days[(week * 7)..<(week * 7 + 7)], id: \.self) { day in
                            MonthCell(calendar: calendar, day: day, today: today, inMonth: CalendarDays.month(of: day) == month)
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                        }
                    }
                }
            }
        }
    }
}

private struct MonthCell: View {
    let calendar: BtdCalendar
    var day: String
    var today: String
    var inMonth: Bool

    var body: some View {
        let model = calendar.grid
        let events = model.events(onDay: day)
        let rows: [Row] = events.filter(\.allDay).map(Row.event)
            + calendar.plane.due(onDay: day).map(Row.item)
            + events.filter { !$0.allDay }.map(Row.event)
            + calendar.plane.finished(onDay: day).map(Row.item)
        GeometryReader { proxy in
            let limit = max(0, Int((proxy.size.height - 26) / 17))
            let shown = rows.count > limit ? max(0, limit - 1) : rows.count
            VStack(alignment: .leading, spacing: 1) {
                HStack {
                    Text(CalendarDays.date(day)?.formatted(.dateTime.day()) ?? "")
                        .font(.system(size: 11.5, weight: day == today ? .bold : .medium).monospacedDigit())
                        .foregroundStyle(day == today ? .white : inMonth ? .white.opacity(0.9) : CalendarStyle.tertiary)
                        .frame(minWidth: 20, minHeight: 20)
                        .background(Circle().fill(day == today ? Color.calendarAccent : .clear))
                    Spacer()
                    WeatherBadge(day: model.briefDays[day])
                }
                ForEach(rows.prefix(shown)) { row in
                    switch row {
                    case .event(let event):
                        if event.allDay {
                            EventChip(event: event, color: Color(hex: model.color(of: event))) { calendar.browser.event = event }
                                .frame(height: 16)
                        } else {
                            HStack(spacing: 4) {
                                Circle().fill(Color(hex: model.color(of: event))).frame(width: 6, height: 6)
                                Text(event.title).font(.system(size: 10.5)).foregroundStyle(.white).lineLimit(1)
                                Spacer(minLength: 0)
                                if proxy.size.width > 110, let start = event.startDate {
                                    Text(CalendarText.time(start)).font(.system(size: 9.5).monospacedDigit()).foregroundStyle(CalendarStyle.tertiary)
                                }
                            }
                            .frame(height: 16)
                            .contentShape(Rectangle())
                            .onTapGesture { calendar.browser.event = event }
                            .accessibilityElement(children: .combine)
                            .accessibilityLabel("\(event.title), \(CalendarText.range(event))")
                        }
                    case .item(let item):
                        CompactItem(item: item, calendar: calendar).frame(height: 16)
                    }
                }
                if rows.count > shown {
                    Text("+\(rows.count - shown) more")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(CalendarStyle.tertiary)
                }
                Spacer(minLength: 0)
            }
            .padding(4)
        }
        .background(day == calendar.browser.selected ? Color.white.opacity(0.06) : .clear)
        .overlay(alignment: .topLeading) {
            Rectangle().fill(CalendarStyle.line).frame(height: 1)
        }
        .overlay(alignment: .leading) {
            Rectangle().fill(CalendarStyle.line).frame(width: 1)
        }
        .opacity(inMonth ? 1 : 0.6)
        .contentShape(Rectangle())
        .onTapGesture(count: 2) {
            calendar.browser.select(day)
            calendar.browser.mode = .day
        }
        .onTapGesture { calendar.browser.selected = day }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(CalendarDays.date(day)?.formatted(date: .complete, time: .omitted) ?? day)
        .accessibilityIdentifier("month.\(day)")
    }

    private enum Row: Identifiable {
        case event(CalendarEvent)
        case item(PlaneItem)

        var id: String {
            switch self {
            case .event(let event): "e.\(event.calendarId).\(event.id)"
            case .item(let item): "i.\(item.id)"
            }
        }
    }
}
