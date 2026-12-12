import Foundation

// The timers' rules without views or timing: a clock that counts down and pauses, a
// stopwatch, the Pomodoro cycle and the day's water. Everything is measured against
// wall-clock dates, so a timer keeps its place across sleep and relaunch, and
// IsleTests checks it all with made-up dates.

/// Counts down from `total`: running toward `end`, or paused with `pausedRemaining` left.
nonisolated struct RunClock: Codable, Equatable, Sendable {
    var total: TimeInterval
    var end: Date?
    var pausedRemaining: TimeInterval

    init(total: TimeInterval) {
        self.total = total
        end = nil
        pausedRemaining = total
    }

    var isRunning: Bool { end != nil }

    func remaining(at now: Date) -> TimeInterval {
        guard let end else { return pausedRemaining }
        return max(0, end.timeIntervalSince(now))
    }

    /// Started at some point and not reset: running, or paused partway.
    var isStarted: Bool { isRunning || pausedRemaining < total }

    func isFinished(at now: Date) -> Bool { isRunning && remaining(at: now) <= 0 }

    /// How much has run, from 0 to 1.
    func progress(at now: Date) -> Double {
        guard total > 0 else { return 0 }
        return min(1, max(0, 1 - remaining(at: now) / total))
    }

    mutating func start(at now: Date) {
        guard !isRunning, pausedRemaining > 0 else { return }
        end = now.addingTimeInterval(pausedRemaining)
    }

    mutating func pause(at now: Date) {
        guard isRunning else { return }
        pausedRemaining = remaining(at: now)
        end = nil
    }

    mutating func reset(total: TimeInterval? = nil) {
        self = RunClock(total: total ?? self.total)
    }

    /// Adds time to the clock, running or not, and to its total so progress stays honest.
    mutating func add(_ seconds: TimeInterval, at now: Date) {
        let remaining = remaining(at: now)
        let added = max(-remaining, seconds)
        total = max(1, total + added)
        if let end {
            self.end = end.addingTimeInterval(added)
        } else {
            pausedRemaining = max(0, pausedRemaining + added)
        }
    }
}

nonisolated struct Stopwatch: Codable, Equatable, Sendable {
    /// When the current run began; nil while stopped.
    var started: Date?
    /// Time from earlier runs.
    var accumulated: TimeInterval = 0
    /// Total elapsed at each lap, oldest first.
    var laps: [TimeInterval] = []

    var isRunning: Bool { started != nil }
    var isStarted: Bool { isRunning || accumulated > 0 }

    func elapsed(at now: Date) -> TimeInterval {
        accumulated + (started.map { max(0, now.timeIntervalSince($0)) } ?? 0)
    }

    mutating func start(at now: Date) {
        guard started == nil else { return }
        started = now
    }

    mutating func stop(at now: Date) {
        guard started != nil else { return }
        accumulated = elapsed(at: now)
        started = nil
    }

    mutating func lap(at now: Date) {
        guard isRunning else { return }
        laps.append(elapsed(at: now))
    }

    mutating func reset() { self = Stopwatch() }

    /// Each lap's own length, newest first, numbered from 1.
    var lapSplits: [(number: Int, split: TimeInterval)] {
        var previous: TimeInterval = 0
        var splits: [(Int, TimeInterval)] = []
        for (index, total) in laps.enumerated() {
            splits.append((index + 1, total - previous))
            previous = total
        }
        return splits.reversed()
    }
}

nonisolated enum PomodoroPhase: String, Codable, Sendable {
    case focus, shortBreak, longBreak

    var title: String {
        switch self {
        case .focus: "Focus"
        case .shortBreak: "Short Break"
        case .longBreak: "Long Break"
        }
    }

    var isBreak: Bool { self != .focus }
}

nonisolated struct PomodoroLengths: Equatable, Sendable {
    var focus: TimeInterval
    var shortBreak: TimeInterval
    var longBreak: TimeInterval
    /// A long break after this many focus sessions.
    var longBreakEvery: Int

    static let standard = PomodoroLengths(focus: 25 * 60, shortBreak: 5 * 60, longBreak: 15 * 60, longBreakEvery: 4)

    func length(of phase: PomodoroPhase) -> TimeInterval {
        switch phase {
        case .focus: focus
        case .shortBreak: shortBreak
        case .longBreak: longBreak
        }
    }
}

nonisolated struct Pomodoro: Codable, Equatable, Sendable {
    var phase: PomodoroPhase = .focus
    /// Focus sessions finished since the last long break.
    var completedInCycle = 0
    /// Focus sessions finished today, and the day they count for.
    var completedToday = 0
    var day: Date?
    var clock: RunClock

    init(lengths: PomodoroLengths) {
        clock = RunClock(total: lengths.focus)
    }

    /// Which focus session this is, or the break follows, from 1 to `longBreakEvery`.
    func session(of lengths: PomodoroLengths) -> Int {
        let every = max(1, lengths.longBreakEvery)
        if phase == .focus { return completedInCycle % every + 1 }
        return completedInCycle == 0 ? every : (completedInCycle - 1) % every + 1
    }

    func focusToday(at now: Date, calendar: Calendar = .current) -> Int {
        guard let day, calendar.isDate(day, inSameDayAs: now) else { return 0 }
        return completedToday
    }

    /// Moves on to the next phase, stopped and full. A finished focus session counts;
    /// a skipped one doesn't.
    mutating func advance(finished: Bool, lengths: PomodoroLengths, at now: Date, calendar: Calendar = .current) {
        let every = max(1, lengths.longBreakEvery)
        switch phase {
        case .focus:
            if finished {
                completedToday = focusToday(at: now, calendar: calendar) + 1
                day = now
            }
            completedInCycle += 1
            phase = completedInCycle % every == 0 ? .longBreak : .shortBreak
        case .shortBreak:
            phase = .focus
        case .longBreak:
            completedInCycle = 0
            phase = .focus
        }
        clock = RunClock(total: lengths.length(of: phase))
    }

    /// Back to the first focus session of a cycle.
    mutating func restart(lengths: PomodoroLengths) {
        phase = .focus
        completedInCycle = 0
        clock = RunClock(total: lengths.focus)
    }

    /// New lengths apply at once to a phase that hasn't started.
    mutating func apply(_ lengths: PomodoroLengths) {
        let total = lengths.length(of: phase)
        if !clock.isStarted, clock.total != total { clock = RunClock(total: total) }
    }
}

nonisolated struct Hydration: Codable, Equatable, Sendable {
    /// The day `glasses` counts for.
    var day: Date?
    var glasses = 0
    var lastDrink: Date?
    var lastReminder: Date?

    func glasses(at now: Date, calendar: Calendar = .current) -> Int {
        guard let day, calendar.isDate(day, inSameDayAs: now) else { return 0 }
        return glasses
    }

    mutating func drink(_ change: Int = 1, at now: Date, calendar: Calendar = .current) {
        glasses = max(0, glasses(at: now, calendar: calendar) + change)
        day = now
        if change > 0 { lastDrink = now }
    }

    /// When to remind next: an interval after the last glass or reminder, or after
    /// `since` (launch) when there's been neither today. Nil once the goal is met
    /// or with reminders off.
    func nextReminder(every interval: TimeInterval, goal: Int, since: Date, at now: Date, calendar: Calendar = .current) -> Date? {
        guard interval > 0, glasses(at: now, calendar: calendar) < goal else { return nil }
        let today = calendar.startOfDay(for: now)
        let anchors = [lastDrink, lastReminder, since].compactMap { $0 }.filter { $0 >= today }
        let anchor = anchors.max() ?? today
        return anchor.addingTimeInterval(interval)
    }
}

nonisolated enum TimerText {
    /// "4:05", "25:00" or "1:02:03". Counting down rounds up, so a clock shows its
    /// full length when it starts and 0:00 only when it's done.
    static func clock(_ seconds: TimeInterval, roundingUp: Bool = false) -> String {
        let whole = max(0, Int(roundingUp ? seconds.rounded(.up) : seconds.rounded(.down)))
        let hours = whole / 3600, minutes = whole / 60 % 60, secs = whole % 60
        if hours > 0 { return String(format: "%d:%02d:%02d", hours, minutes, secs) }
        return String(format: "%d:%02d", minutes, secs)
    }

    /// The stopwatch, with tenths: "1:23.4".
    static func precise(_ seconds: TimeInterval) -> String {
        let tenths = Int((max(0, seconds) * 10).rounded(.down))
        return "\(clock(Double(tenths / 10))).\(tenths % 10)"
    }

    /// "25 min", "1 hr", "1 hr 30 min".
    static func minutes(_ seconds: TimeInterval) -> String {
        let minutes = Int((seconds / 60).rounded())
        if minutes < 60 { return "\(minutes) min" }
        let hours = minutes / 60, rest = minutes % 60
        return rest == 0 ? "\(hours) hr" : "\(hours) hr \(rest) min"
    }
}
