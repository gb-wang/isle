import Foundation
import Testing

// The timers' rules on made-up dates: no clock runs.

private let t0 = Date(timeIntervalSinceReferenceDate: 800_000_000)

private func utc() -> Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    return calendar
}

@Test func clockCountsDownPausesAndResumes() {
    var clock = RunClock(total: 300)
    #expect(!clock.isStarted)
    clock.start(at: t0)
    #expect(clock.remaining(at: t0 + 100) == 200)
    clock.pause(at: t0 + 100)
    #expect(!clock.isRunning && clock.isStarted)
    #expect(clock.remaining(at: t0 + 1000) == 200)
    clock.start(at: t0 + 1000)
    #expect(clock.end == t0 + 1200)
    #expect(clock.isFinished(at: t0 + 1200))
    #expect(clock.progress(at: t0 + 1050) == 0.5)
    clock.reset()
    #expect(clock.remaining(at: t0) == 300 && !clock.isStarted)
}

@Test func addingTimeKeepsProgressHonest() {
    var clock = RunClock(total: 60)
    clock.start(at: t0)
    clock.add(60, at: t0 + 30)
    #expect(clock.total == 120)
    #expect(clock.remaining(at: t0 + 30) == 90)
    // Taking away more than is left ends it, never goes negative.
    clock.add(-500, at: t0 + 30)
    #expect(clock.remaining(at: t0 + 30) == 0)
}

@Test func stopwatchKeepsTimeAcrossStopsAndSplitsLaps() {
    var watch = Stopwatch()
    watch.start(at: t0)
    watch.lap(at: t0 + 10)
    watch.stop(at: t0 + 25)
    watch.start(at: t0 + 100)
    watch.lap(at: t0 + 105)
    #expect(watch.elapsed(at: t0 + 110) == 35)
    #expect(watch.lapSplits.map(\.number) == [2, 1])
    #expect(watch.lapSplits.map(\.split) == [20, 10])
    watch.stop(at: t0 + 110)
    watch.reset()
    #expect(!watch.isStarted && watch.laps.isEmpty)
}

@Test func pomodoroCyclesToALongBreak() {
    let lengths = PomodoroLengths.standard
    var pomodoro = Pomodoro(lengths: lengths)
    var phases: [PomodoroPhase] = []
    var sessions: [Int] = []
    for _ in 0..<9 {
        sessions.append(pomodoro.session(of: lengths))
        pomodoro.advance(finished: true, lengths: lengths, at: t0, calendar: utc())
        phases.append(pomodoro.phase)
    }
    #expect(phases == [.shortBreak, .focus, .shortBreak, .focus, .shortBreak, .focus, .longBreak, .focus, .shortBreak])
    #expect(sessions == [1, 1, 2, 2, 3, 3, 4, 4, 1])
    #expect(pomodoro.focusToday(at: t0, calendar: utc()) == 5)
    #expect(pomodoro.clock.total == lengths.shortBreak)
}

@Test func skippedFocusDoesNotCountTowardToday() {
    let lengths = PomodoroLengths.standard
    var pomodoro = Pomodoro(lengths: lengths)
    pomodoro.advance(finished: false, lengths: lengths, at: t0, calendar: utc())
    #expect(pomodoro.phase == .shortBreak)
    #expect(pomodoro.focusToday(at: t0, calendar: utc()) == 0)
}

@Test func pomodoroCountStartsOverTomorrow() {
    let lengths = PomodoroLengths.standard
    var pomodoro = Pomodoro(lengths: lengths)
    pomodoro.advance(finished: true, lengths: lengths, at: t0, calendar: utc())
    #expect(pomodoro.focusToday(at: t0 + 86_400, calendar: utc()) == 0)
}

@Test func newLengthsOnlyChangeAnUnstartedPhase() {
    var pomodoro = Pomodoro(lengths: .standard)
    var shorter = PomodoroLengths.standard
    shorter.focus = 50 * 60
    pomodoro.apply(shorter)
    #expect(pomodoro.clock.total == 50 * 60)
    pomodoro.clock.start(at: t0)
    pomodoro.apply(.standard)
    #expect(pomodoro.clock.total == 50 * 60)
}

@Test func waterCountsPerDayAndRemindsUntilTheGoal() {
    let calendar = utc()
    var water = Hydration()
    let morning = calendar.startOfDay(for: t0) + 9 * 3600
    #expect(water.nextReminder(every: 3600, goal: 2, since: morning, at: morning, calendar: calendar) == morning + 3600)
    water.drink(at: morning + 600, calendar: calendar)
    #expect(water.glasses(at: morning + 600, calendar: calendar) == 1)
    #expect(water.nextReminder(every: 3600, goal: 2, since: morning, at: morning + 700, calendar: calendar) == morning + 4200)
    water.drink(at: morning + 800, calendar: calendar)
    #expect(water.nextReminder(every: 3600, goal: 2, since: morning, at: morning + 900, calendar: calendar) == nil)
    #expect(water.nextReminder(every: 0, goal: 9, since: morning, at: morning, calendar: calendar) == nil)
    // Tomorrow starts at zero, and yesterday's glasses don't push the reminder.
    let tomorrow = morning + 86_400
    #expect(water.glasses(at: tomorrow, calendar: calendar) == 0)
    #expect(water.nextReminder(every: 3600, goal: 2, since: morning, at: tomorrow, calendar: calendar)
        == calendar.startOfDay(for: tomorrow) + 3600)
    water.drink(-5, at: tomorrow, calendar: calendar)
    #expect(water.glasses(at: tomorrow, calendar: calendar) == 0)
}

@Test func timesFormat() {
    #expect(TimerText.clock(1500, roundingUp: true) == "25:00")
    #expect(TimerText.clock(1499.2, roundingUp: true) == "25:00")
    #expect(TimerText.clock(0.4, roundingUp: true) == "0:01")
    #expect(TimerText.clock(3723) == "1:02:03")
    #expect(TimerText.precise(83.47) == "1:23.4")
    #expect(TimerText.minutes(25 * 60) == "25 min")
    #expect(TimerText.minutes(90 * 60) == "1 hr 30 min")
    #expect(TimerText.minutes(3600) == "1 hr")
}
