import SwiftUI

extension Color {
    static let pomodoroFocus = Color(red: 1, green: 0.42, blue: 0.35)
    static let pomodoroBreak = Color.mint
    static let countdownTint = Color.orange
    static let waterTint = Color(red: 0.3, green: 0.75, blue: 1)
}

extension FocusTimers {
    func tint(for mode: TimerMode) -> Color {
        switch mode {
        case .pomodoro: pomodoro.phase.isBreak ? .pomodoroBreak : .pomodoroFocus
        case .countdown: .countdownTint
        case .stopwatch: .white
        case .water: .waterTint
        }
    }
}

/// Redraws `content` every `interval` while running, on the clock's own second
/// boundaries so the digits change when they should; stopped, it draws once.
struct Ticking<Content: View>: View {
    var anchor: Date?
    var interval: TimeInterval = 1
    @ViewBuilder var content: (Date) -> Content

    var body: some View {
        if let anchor {
            TimelineView(.periodic(from: anchor, by: interval)) { context in
                content(context.date)
            }
        } else {
            content(Date())
        }
    }
}

enum TickAnchor {
    /// A past moment a whole number of seconds before `end`, so ticks land just after
    /// each second of a countdown turns over.
    static func ending(_ end: Date?) -> Date? {
        guard let end else { return nil }
        let left = end.timeIntervalSinceNow
        return end.addingTimeInterval(-(left.rounded(.up) + 1) + 0.02)
    }
}

// MARK: - Open notch

/// The Timers tab: Focus (Pomodoro), Timer, Stopwatch and Water, one at a time.
struct TimersView: View {
    let timers: FocusTimers

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 4) {
                ForEach(TimerMode.allCases) { mode in
                    HeaderButton(isSelected: timers.mode == mode, help: mode.title) {
                        timers.mode = mode
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: mode.symbol)
                                .font(.system(size: 11, weight: .semibold))
                            Text(mode.title)
                                .font(.system(size: 11.5, weight: .semibold))
                            if isRunning(mode), timers.mode != mode {
                                Circle().fill(timers.tint(for: mode)).frame(width: 5, height: 5)
                            }
                        }
                    }
                    .accessibilityIdentifier("timers.\(mode.rawValue)")
                }
            }
            .frame(maxWidth: .infinity)

            Group {
                switch timers.mode {
                case .pomodoro: PomodoroPanel(timers: timers)
                case .countdown: CountdownPanel(timers: timers)
                case .stopwatch: StopwatchPanel(timers: timers)
                case .water: WaterPanel(timers: timers)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .transition(.opacity)
        }
        .animation(Motion.standard, value: timers.mode)
    }

    private func isRunning(_ mode: TimerMode) -> Bool {
        switch mode {
        case .pomodoro: timers.pomodoro.clock.isRunning
        case .countdown: timers.countdown.isRunning
        case .stopwatch: timers.stopwatch.isRunning
        case .water: false
        }
    }
}

/// A ring with the time in it.
private struct ClockDial: View {
    var progress: Double
    var tint: Color
    var time: String
    var caption: String?

    var body: some View {
        ZStack {
            ProgressRing(progress: progress, tint: tint, lineWidth: 5)
            VStack(spacing: 0) {
                Text(time)
                    .font(.system(size: time.count > 5 ? 15 : 19, weight: .semibold, design: .rounded).monospacedDigit())
                    .foregroundStyle(.white)
                    .contentTransition(.numericText(countsDown: true))
                if let caption {
                    Text(caption)
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.5))
                }
            }
        }
        .frame(width: 88, height: 88)
    }
}

private struct PanelTitle: View {
    var title: String
    var detail: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.white)
            if let detail {
                Text(detail)
                    .font(.system(size: 11, weight: .medium).monospacedDigit())
                    .foregroundStyle(.white.opacity(0.5))
                    .lineLimit(1)
            }
        }
    }
}

/// Reset or skip on the sides, start and pause in the middle.
private struct ClockControls: View {
    var isRunning: Bool
    var canStart = true
    var leading: (symbol: String, help: String, enabled: Bool, action: () -> Void)
    var toggle: () -> Void
    var trailing: (symbol: String, help: String, enabled: Bool, action: () -> Void)?

    var body: some View {
        HStack(spacing: 4) {
            PlayerButton(symbol: leading.symbol, size: 13, action: leading.action)
                .help(leading.help)
                .accessibilityLabel(leading.help)
                .disabled(!leading.enabled)
            PlayerButton(symbol: isRunning ? "pause.fill" : "play.fill", size: 22, action: toggle)
                .help(isRunning ? "Pause" : "Start")
                .accessibilityLabel(isRunning ? "Pause" : "Start")
                .disabled(!canStart && !isRunning)
                .accessibilityIdentifier("timers.toggle")
            if let trailing {
                PlayerButton(symbol: trailing.symbol, size: 13, action: trailing.action)
                    .help(trailing.help)
                    .accessibilityLabel(trailing.help)
                    .disabled(!trailing.enabled)
            }
        }
    }
}

private struct PomodoroPanel: View {
    let timers: FocusTimers

    var body: some View {
        let pomodoro = timers.pomodoro
        let lengths = timers.prefs.pomodoroLengths
        let tint = timers.tint(for: .pomodoro)
        HStack(spacing: 18) {
            Ticking(anchor: TickAnchor.ending(pomodoro.clock.end)) { now in
                ClockDial(
                    progress: pomodoro.clock.progress(at: now), tint: tint,
                    time: TimerText.clock(pomodoro.clock.remaining(at: now), roundingUp: true)
                )
            }
            VStack(alignment: .leading, spacing: 8) {
                PanelTitle(
                    title: pomodoro.phase.title,
                    detail: "Session \(pomodoro.session(of: lengths)) of \(lengths.longBreakEvery) · \(pomodoro.focusToday(at: Date())) today"
                )
                SessionDots(
                    total: lengths.longBreakEvery, done: pomodoro.completedInCycle % max(1, lengths.longBreakEvery),
                    isFull: pomodoro.phase == .longBreak, tint: .pomodoroFocus
                )
            }
            Spacer(minLength: 0)
            ClockControls(
                isRunning: pomodoro.clock.isRunning,
                leading: ("arrow.counterclockwise", pomodoro.clock.isStarted ? "Restart this session" : "Start over from the first session",
                          pomodoro.clock.isStarted || pomodoro.completedInCycle > 0 || pomodoro.phase != .focus,
                          { timers.resetPomodoro() }),
                toggle: { timers.togglePomodoro() },
                trailing: ("forward.end.fill", pomodoro.phase.isBreak ? "Skip the break" : "Skip to the break", true, { timers.skipPomodoro() })
            )
        }
        .animation(Motion.standard, value: pomodoro.phase)
    }
}

private struct SessionDots: View {
    var total: Int
    var done: Int
    var isFull: Bool
    var tint: Color

    var body: some View {
        HStack(spacing: 5) {
            ForEach(0..<max(1, min(total, 12)), id: \.self) { index in
                Circle()
                    .fill(index < done || isFull ? tint : .white.opacity(0.18))
                    .frame(width: 7, height: 7)
            }
        }
    }
}

private struct CountdownPanel: View {
    let timers: FocusTimers

    var body: some View {
        let clock = timers.countdown
        HStack(spacing: 18) {
            Ticking(anchor: TickAnchor.ending(clock.end)) { now in
                ClockDial(
                    progress: clock.progress(at: now), tint: .countdownTint,
                    time: TimerText.clock(clock.remaining(at: now), roundingUp: true)
                )
            }
            if clock.isStarted {
                VStack(alignment: .leading, spacing: 3) {
                    PanelTitle(title: clock.isRunning ? "Running" : "Paused", detail: "of \(TimerText.minutes(clock.total))")
                    if let end = clock.end {
                        Text("Ends at \(end, format: .dateTime.hour().minute())")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.white.opacity(0.5))
                    }
                }
                .transition(.opacity)
            } else {
                PresetGrid(selected: clock.total) { timers.setCountdown($0) }
                    .transition(.opacity)
            }
            Spacer(minLength: 0)
            ClockControls(
                isRunning: clock.isRunning,
                leading: clock.isStarted
                    ? ("arrow.counterclockwise", "Reset", true, { timers.resetCountdown() })
                    : ("minus", "A minute less", clock.total > 60, { timers.adjustCountdown(by: -60) }),
                toggle: { timers.toggleCountdown() },
                trailing: ("plus", "A minute more", true, { timers.adjustCountdown(by: 60) })
            )
        }
        .animation(Motion.standard, value: clock.isStarted)
    }
}

private struct PresetGrid: View {
    var selected: TimeInterval
    var choose: (TimeInterval) -> Void

    var body: some View {
        let presets = FocusTimers.countdownPresets
        let rows = [Array(presets.prefix(5)), Array(presets.dropFirst(5))]
        VStack(alignment: .leading, spacing: 6) {
            ForEach(rows.indices, id: \.self) { row in
                HStack(spacing: 6) {
                    ForEach(rows[row], id: \.self) { seconds in
                        Button { choose(seconds) } label: {
                            Text(seconds >= 3600 ? "\(Int(seconds / 3600))h" : "\(Int(seconds / 60))m")
                                .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                                .foregroundStyle(seconds == selected ? .black : .white.opacity(0.85))
                                .frame(width: 38, height: 24)
                                .background(Capsule().fill(seconds == selected ? Color.countdownTint : .white.opacity(0.1)))
                                .contentShape(Capsule())
                        }
                        .buttonStyle(PressScaleStyle())
                    }
                }
            }
        }
    }
}

private struct StopwatchPanel: View {
    let timers: FocusTimers

    var body: some View {
        let stopwatch = timers.stopwatch
        HStack(spacing: 18) {
            Ticking(anchor: stopwatch.started, interval: 0.1) { now in
                Text(TimerText.precise(stopwatch.elapsed(at: now)))
                    .font(.system(size: 34, weight: .semibold, design: .rounded).monospacedDigit())
                    .foregroundStyle(.white)
                    .frame(minWidth: 140, alignment: .leading)
            }
            VStack(alignment: .leading, spacing: 3) {
                ForEach(stopwatch.lapSplits.prefix(4), id: \.number) { lap in
                    HStack(spacing: 10) {
                        Text("Lap \(lap.number)")
                            .foregroundStyle(.white.opacity(0.5))
                        Text(TimerText.precise(lap.split))
                            .foregroundStyle(.white.opacity(0.9))
                    }
                    .font(.system(size: 11, weight: .medium).monospacedDigit())
                }
            }
            .animation(Motion.standard, value: stopwatch.laps.count)
            Spacer(minLength: 0)
            ClockControls(
                isRunning: stopwatch.isRunning,
                leading: stopwatch.isRunning
                    ? ("flag.fill", "Lap", true, { timers.lapOrReset() })
                    : ("arrow.counterclockwise", "Reset", stopwatch.isStarted, { timers.lapOrReset() }),
                toggle: { timers.toggleStopwatch() }
            )
        }
    }
}

private struct WaterPanel: View {
    let timers: FocusTimers

    var body: some View {
        let goal = timers.prefs.waterGoal
        let glasses = timers.water.glasses(at: Date())
        let ml = glasses * timers.prefs.waterGlassML
        HStack(spacing: 18) {
            ZStack {
                ProgressRing(progress: Double(glasses) / Double(max(1, goal)), tint: .waterTint, lineWidth: 5)
                VStack(spacing: 1) {
                    Image(systemName: glasses >= goal ? "checkmark" : "drop.fill")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Color.waterTint)
                    Text("\(glasses)/\(goal)")
                        .font(.system(size: 15, weight: .semibold, design: .rounded).monospacedDigit())
                        .foregroundStyle(.white)
                        .contentTransition(.numericText(value: Double(glasses)))
                }
            }
            .frame(width: 88, height: 88)
            VStack(alignment: .leading, spacing: 3) {
                PanelTitle(
                    title: glasses >= goal ? "Goal reached" : "\(goal - glasses) \(goal - glasses == 1 ? "glass" : "glasses") to go",
                    detail: "\(ml.formatted()) of \((goal * timers.prefs.waterGlassML).formatted()) ml today"
                )
                Text(reminderText)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.white.opacity(0.5))
            }
            Spacer(minLength: 0)
            HStack(spacing: 4) {
                PlayerButton(symbol: "minus", size: 13) { timers.drink(-1) }
                    .help("One glass less")
                    .accessibilityLabel("One glass less")
                    .disabled(glasses == 0)
                Button { timers.drink() } label: {
                    Label("Glass", systemImage: "plus")
                }
                .buttonStyle(PillButtonStyle())
                .help("Drank a glass of water")
                .accessibilityIdentifier("timers.drink")
            }
        }
        .animation(Motion.standard, value: glasses)
    }

    private var reminderText: String {
        if timers.prefs.waterReminderMinutes == 0 { return "Reminders off" }
        guard let next = timers.nextWaterReminder else { return "No more reminders today" }
        return "Next reminder at \(next.formatted(date: .omitted, time: .shortened))"
    }
}

// MARK: - Closed notch

/// A running timer on the closed notch: its ring on the left, the time on the right.
struct TimerLiveView: View {
    let model: NotchModel

    var body: some View {
        let timers = model.timers
        let fit = WingFit(wing: model.timerWing, height: model.geometry.notchSize.height)
        let mode = timers.runningMode ?? .stopwatch
        let tint = timers.tint(for: mode)
        Ticking(anchor: anchor(mode)) { now in
            WingsLayout(notchWidth: model.geometry.notchSize.width, inset: fit.inset) {
                ZStack {
                    if let progress = progress(mode, now) {
                        ProgressRing(progress: progress, tint: tint, lineWidth: 2.5)
                    }
                    Image(systemName: mode == .pomodoro && timers.pomodoro.phase.isBreak ? "cup.and.saucer.fill" : mode.symbol)
                        .font(.system(size: fit.content * (mode == .stopwatch ? 0.7 : 0.42), weight: .semibold))
                        .foregroundStyle(tint)
                }
                .frame(width: fit.content, height: fit.content)
            } trailing: {
                Text(time(mode, now))
                    .font(.system(size: 12.5, weight: .semibold, design: .rounded).monospacedDigit())
                    .foregroundStyle(mode == .stopwatch ? .white : tint)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
        }
    }

    private func anchor(_ mode: TimerMode) -> Date? {
        let timers = model.timers
        switch mode {
        case .pomodoro: return TickAnchor.ending(timers.pomodoro.clock.end)
        case .countdown: return TickAnchor.ending(timers.countdown.end)
        case .stopwatch, .water: return timers.stopwatch.started
        }
    }

    private func progress(_ mode: TimerMode, _ now: Date) -> Double? {
        switch mode {
        case .pomodoro: model.timers.pomodoro.clock.progress(at: now)
        case .countdown: model.timers.countdown.progress(at: now)
        case .stopwatch, .water: nil
        }
    }

    private func time(_ mode: TimerMode, _ now: Date) -> String {
        let timers = model.timers
        switch mode {
        case .pomodoro: return TimerText.clock(timers.pomodoro.clock.remaining(at: now), roundingUp: true)
        case .countdown: return TimerText.clock(timers.countdown.remaining(at: now), roundingUp: true)
        case .stopwatch, .water: return TimerText.clock(timers.stopwatch.elapsed(at: now))
        }
    }
}

/// A Pomodoro phase or the countdown ending, or a reminder to drink.
struct TimerPeek: View {
    let alert: TimerAlert
    let notchWidth: CGFloat

    var body: some View {
        WingsLayout(notchWidth: notchWidth) {
            HStack(spacing: 6) {
                Image(systemName: symbol).foregroundStyle(tint)
                Text(title).foregroundStyle(.white).lineLimit(1)
            }
            .font(.system(size: 12, weight: .semibold))
        } trailing: {
            Text(detail)
                .font(.system(size: 12, weight: .semibold).monospacedDigit())
                .foregroundStyle(.white.opacity(0.7))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
    }

    private var symbol: String {
        switch alert {
        case .phaseDone(let finished, _, _, _): finished.isBreak ? "brain.head.profile" : "cup.and.saucer.fill"
        case .countdownDone: "timer"
        case .drink: "drop.fill"
        }
    }

    private var tint: Color {
        switch alert {
        case .phaseDone(let finished, _, _, _): finished.isBreak ? .pomodoroFocus : .pomodoroBreak
        case .countdownDone: .countdownTint
        case .drink: .waterTint
        }
    }

    private var title: String {
        switch alert {
        case .phaseDone(let finished, _, _, _): finished.isBreak ? "Break over" : "Focus done"
        case .countdownDone: "Time's up"
        case .drink: "Drink water"
        }
    }

    private var detail: String {
        switch alert {
        case .phaseDone(_, let next, let length, let autoStarted):
            autoStarted ? "\(next.isBreak ? "Break" : "Focus") \(TimerText.minutes(length))" : "Start \(next.isBreak ? "break" : "focus")"
        case .countdownDone(let total): TimerText.minutes(total)
        case .drink(let glasses, let goal): "\(glasses) of \(goal)"
        }
    }
}
