import AppKit
import Observation

enum TimerMode: String, CaseIterable, Identifiable, Codable {
    case pomodoro, countdown, stopwatch, water

    var id: Self { self }

    var title: String {
        switch self {
        case .pomodoro: "Focus"
        case .countdown: "Timer"
        case .stopwatch: "Stopwatch"
        case .water: "Water"
        }
    }

    var symbol: String {
        switch self {
        case .pomodoro: "brain.head.profile"
        case .countdown: "timer"
        case .stopwatch: "stopwatch"
        case .water: "drop.fill"
        }
    }
}

/// What a timer has to say on the closed notch.
enum TimerAlert: Equatable {
    /// A Pomodoro phase ended; `next` is what comes now.
    case phaseDone(finished: PomodoroPhase, next: PomodoroPhase, nextLength: TimeInterval, autoStarted: Bool)
    case countdownDone(TimeInterval)
    case drink(glasses: Int, goal: Int)
}

/// Pomodoro, a countdown, a stopwatch and the day's water. One task sleeps until the
/// next thing that's due (a clock running out, a water reminder) instead of ticking;
/// the views keep their own time while they show.
@Observable
final class FocusTimers {
    var mode: TimerMode = .pomodoro { didSet { save() } }
    private(set) var pomodoro: Pomodoro
    private(set) var countdown: RunClock
    private(set) var stopwatch = Stopwatch()
    private(set) var water = Hydration()

    @ObservationIgnored var onAlert: ((TimerAlert) -> Void)?

    @ObservationIgnored let prefs: Preferences
    @ObservationIgnored private let launched = Date()
    @ObservationIgnored private var wakeTask: Task<Void, Never>?
    @ObservationIgnored private static let storageKey = "timers.state"

    private struct Stored: Codable {
        var mode: TimerMode
        var pomodoro: Pomodoro
        var countdown: RunClock
        var stopwatch: Stopwatch
        var water: Hydration
    }

    static let countdownPresets: [TimeInterval] = [1, 3, 5, 10, 15, 25, 30, 45, 60].map { $0 * 60 }

    init(prefs: Preferences) {
        self.prefs = prefs
        pomodoro = Pomodoro(lengths: prefs.pomodoroLengths)
        countdown = RunClock(total: TimeInterval(prefs.lastCountdownSeconds))
        if let data = UserDefaults.standard.data(forKey: Self.storageKey),
           let stored = try? JSONDecoder().decode(Stored.self, from: data) {
            mode = stored.mode
            pomodoro = stored.pomodoro
            countdown = stored.countdown
            stopwatch = stored.stopwatch
            water = stored.water
        }
    }

    func start() {
        // A clock that ran out while Isle wasn't running ends quietly.
        finishDue(at: Date(), quietIfLateBy: 60)
        schedule()
    }

    func stop() {
        wakeTask?.cancel()
        wakeTask = nil
    }

    func preferencesChanged() {
        pomodoro.apply(prefs.pomodoroLengths)
        save()
        schedule()
    }

    // MARK: State for the closed notch

    /// A running clock, for the closed notch's wings: the one ending soonest, then the stopwatch.
    var runningMode: TimerMode? {
        let now = Date()
        let clocks: [(TimerMode, RunClock)] = [(.pomodoro, pomodoro.clock), (.countdown, countdown)]
        if let soonest = clocks.filter({ $0.1.isRunning }).min(by: { $0.1.remaining(at: now) < $1.1.remaining(at: now) }) {
            return soonest.0
        }
        return stopwatch.isRunning ? .stopwatch : nil
    }

    var isAnyRunning: Bool { runningMode != nil }

    // MARK: Pomodoro

    var pomodoroTint: NSColor {
        pomodoro.phase.isBreak ? .systemMint : NSColor(red: 1, green: 0.42, blue: 0.35, alpha: 1)
    }

    func togglePomodoro() {
        let now = Date()
        if pomodoro.clock.isRunning { pomodoro.clock.pause(at: now) } else { pomodoro.clock.start(at: now) }
        changed()
    }

    func skipPomodoro() {
        let wasRunning = pomodoro.clock.isRunning
        pomodoro.advance(finished: false, lengths: prefs.pomodoroLengths, at: Date())
        if wasRunning { pomodoro.clock.start(at: Date()) }
        changed()
    }

    func resetPomodoro() {
        if pomodoro.clock.isStarted {
            pomodoro.clock.reset(total: prefs.pomodoroLengths.length(of: pomodoro.phase))
        } else {
            pomodoro.restart(lengths: prefs.pomodoroLengths)
        }
        changed()
    }

    // MARK: Countdown

    func toggleCountdown() {
        let now = Date()
        if countdown.isRunning { countdown.pause(at: now) } else { countdown.start(at: now) }
        changed()
    }

    func setCountdown(_ seconds: TimeInterval) {
        let seconds = min(max(seconds, 60), 24 * 3600)
        countdown.reset(total: seconds)
        prefs.lastCountdownSeconds = Int(seconds)
        changed()
    }

    /// Plus or minus a minute: before it starts, the length; after, the time left.
    func adjustCountdown(by seconds: TimeInterval) {
        if countdown.isStarted {
            countdown.add(seconds, at: Date())
            changed()
        } else {
            setCountdown(countdown.total + seconds)
        }
    }

    func resetCountdown() {
        countdown.reset()
        changed()
    }

    // MARK: Stopwatch

    func toggleStopwatch() {
        let now = Date()
        if stopwatch.isRunning { stopwatch.stop(at: now) } else { stopwatch.start(at: now) }
        changed()
    }

    func lapOrReset() {
        if stopwatch.isRunning { stopwatch.lap(at: Date()) } else { stopwatch.reset() }
        changed()
    }

    // MARK: Water

    func drink(_ change: Int = 1) {
        water.drink(change, at: Date())
        changed()
    }

    var nextWaterReminder: Date? {
        water.nextReminder(
            every: TimeInterval(prefs.waterReminderMinutes * 60), goal: prefs.waterGoal,
            since: launched, at: Date()
        )
    }

    // MARK: Timing

    private func changed() {
        save()
        schedule()
    }

    /// Sleeps until the next clock runs out or water reminder is due, then handles it.
    /// Wakes at least every 10 minutes, so a new day and changed settings are noticed.
    private func schedule() {
        wakeTask?.cancel()
        let now = Date()
        var due = [pomodoro.clock.end, countdown.end, nextWaterReminder].compactMap { $0 }
        due.append(now.addingTimeInterval(600))
        let next = due.min()!
        wakeTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(max(0.05, next.timeIntervalSince(now))))
            guard !Task.isCancelled, let self else { return }
            self.finishDue(at: Date(), quietIfLateBy: nil)
            self.schedule()
        }
    }

    private func finishDue(at now: Date, quietIfLateBy lateness: TimeInterval?) {
        func isQuiet(_ end: Date?) -> Bool {
            guard let lateness, let end else { return false }
            return now.timeIntervalSince(end) > lateness
        }

        if pomodoro.clock.isFinished(at: now) {
            let quiet = isQuiet(pomodoro.clock.end)
            let finished = pomodoro.phase
            let lengths = prefs.pomodoroLengths
            pomodoro.advance(finished: true, lengths: lengths, at: now)
            let autoStart = prefs.pomodoroAutoStart && !quiet
            if autoStart { pomodoro.clock.start(at: now) }
            if !quiet {
                alert(.phaseDone(finished: finished, next: pomodoro.phase,
                                 nextLength: lengths.length(of: pomodoro.phase), autoStarted: autoStart))
            }
        }
        if countdown.isFinished(at: now) {
            let quiet = isQuiet(countdown.end)
            let total = countdown.total
            countdown.reset()
            if !quiet { alert(.countdownDone(total)) }
        }
        if lateness == nil, let reminder = nextWaterReminder, reminder <= now {
            water.lastReminder = now
            alert(.drink(glasses: water.glasses(at: now), goal: prefs.waterGoal))
        }
        save()
    }

    private func alert(_ alert: TimerAlert) {
        if prefs.timerSound {
            var name = "Glass"
            if case .drink = alert { name = "Bottle" }
            NSSound(named: NSSound.Name(name))?.play()
        }
        onAlert?(alert)
    }

    private func save() {
        let stored = Stored(mode: mode, pomodoro: pomodoro, countdown: countdown, stopwatch: stopwatch, water: water)
        if let data = try? JSONEncoder().encode(stored) {
            UserDefaults.standard.set(data, forKey: Self.storageKey)
        }
    }

    #if DEBUG
    /// Previews for scripts/islectl.sh: a clock about to run out, a reminder now.
    func preview(_ what: String) {
        let now = Date()
        switch what {
        case "pomodoro":
            pomodoro.clock = RunClock(total: prefs.pomodoroLengths.focus)
            pomodoro.clock.start(at: now.addingTimeInterval(-(prefs.pomodoroLengths.focus - 5)))
        case "countdown":
            countdown = RunClock(total: 300)
            countdown.start(at: now.addingTimeInterval(-295))
        case "stopwatch":
            stopwatch = Stopwatch(started: now.addingTimeInterval(-83), accumulated: 0, laps: [31.2, 62.9])
        case "water":
            alert(.drink(glasses: water.glasses(at: now), goal: prefs.waterGoal))
            return
        default:
            return
        }
        changed()
    }
    #endif
}
