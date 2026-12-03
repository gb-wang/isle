import Foundation

/// A single deadline drives both timer surfaces, including after sleep.
public struct PomodoroClock: Codable, Sendable {
    public init() {}
    public enum Phase: String, Codable, CaseIterable, Sendable, Identifiable {
        case focus = "Focus", shortBreak = "Short break", longBreak = "Long break"
        public var id: Self { self }
        public var duration: TimeInterval {
            switch self { case .focus: 1500; case .shortBreak: 300; case .longBreak: 900 }
        }
    }
    public var focusMinutes = 25
    public var shortBreakMinutes = 5
    public var longBreakMinutes = 15
    public var duration: TimeInterval { TimeInterval((phase == .focus ? focusMinutes : phase == .shortBreak ? shortBreakMinutes : longBreakMinutes) * 60) }
    public mutating func configure(focus: Int, shortBreak: Int, longBreak: Int) {
        focusMinutes = max(1, min(120, focus)); shortBreakMinutes = max(1, min(60, shortBreak)); longBreakMinutes = max(1, min(90, longBreak)); reset()
    }
    public private(set) var phase: Phase = .focus
    public private(set) var remaining: TimeInterval = 1500
    public private(set) var deadline: Date?
    public private(set) var completed = false
    public private(set) var focusSessions = 0
    public var running: Bool { deadline != nil }
    public var nextPhase: Phase { phase == .focus ? (focusSessions.isMultiple(of: 4) ? .longBreak : .shortBreak) : .focus }
    public func seconds(at now: Date) -> Int { Int(ceil(max(0, deadline.map { $0.timeIntervalSince(now) } ?? remaining))) }
    public func display(at now: Date) -> String {
        let value = seconds(at: now)
        return String(format: "%02d:%02d", value / 60, value % 60)
    }
    public mutating func toggle(at now: Date) {
        refresh(at: now)
        guard !completed else { return }
        if let deadline {
            remaining = max(0, deadline.timeIntervalSince(now)); self.deadline = nil
        } else { deadline = now.addingTimeInterval(remaining) }
    }
    public mutating func refresh(at now: Date) {
        guard let deadline, now >= deadline else { return }
        self.deadline = nil; remaining = 0; completed = true
        if phase == .focus { focusSessions += 1 }
    }
    public mutating func select(_ phase: Phase) {
        self.phase = phase; remaining = duration; deadline = nil; completed = false
    }
    public mutating func reset() { select(phase) }
    public mutating func startNext(at now: Date) { select(nextPhase); toggle(at: now) }
}
