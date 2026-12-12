import Foundation
import Observation

/// Where the teleprompter's script is: points scrolled, growing at the chosen speed
/// while it plays, and stopping by itself at the end.
@Observable
final class Teleprompter {
    private(set) var isPlaying = false
    /// Points scrolled at `playStart`, or for good while paused.
    private(set) var baseOffset: CGFloat = 0
    private(set) var playStart: Date?

    /// The script's laid-out height; the view reports it.
    @ObservationIgnored var contentHeight: CGFloat = 0

    @ObservationIgnored let prefs: Preferences
    @ObservationIgnored private var endTask: Task<Void, Never>?

    static let speeds = [10, 15, 20, 25, 30, 40, 50, 60, 75, 90, 110, 130]
    static let fontSizes = [16, 18, 20, 22, 24, 28, 32, 36, 42]

    init(prefs: Preferences) {
        self.prefs = prefs
    }

    var speed: CGFloat { CGFloat(prefs.teleprompterSpeed) }
    /// Stops with the last line at the top, right under the camera.
    private var maxOffset: CGFloat { max(0, contentHeight - CGFloat(prefs.teleprompterFontSize) * 1.5) }

    func offset(at now: Date) -> CGFloat {
        let running = playStart.map { CGFloat(now.timeIntervalSince($0)) * speed } ?? 0
        return min(maxOffset, max(0, baseOffset + running))
    }

    var isAtEnd: Bool { contentHeight > 0 && offset(at: Date()) >= maxOffset - 0.5 }

    func toggle() {
        if isPlaying { pause() } else { play() }
    }

    func play() {
        guard !isPlaying, !prefs.teleprompterScript.isEmpty else { return }
        if isAtEnd { baseOffset = 0 }
        isPlaying = true
        playStart = Date()
        scheduleEnd()
    }

    func pause() {
        guard isPlaying else { return }
        baseOffset = offset(at: Date())
        playStart = nil
        isPlaying = false
        endTask?.cancel()
    }

    func restart() {
        baseOffset = 0
        if isPlaying { playStart = Date() }
        scheduleEnd()
    }

    /// Moves the script by hand (a drag or scroll), playing or not.
    func nudge(by points: CGFloat) {
        let now = Date()
        baseOffset = min(maxOffset, max(0, offset(at: now) + points))
        if isPlaying { playStart = now }
        scheduleEnd()
    }

    /// One step faster or slower, keeping the place.
    func changeSpeed(by steps: Int) {
        let speeds = Self.speeds
        let index = speeds.firstIndex { $0 >= prefs.teleprompterSpeed } ?? speeds.count - 1
        let next = speeds[min(speeds.count - 1, max(0, index + steps))]
        rebase()
        prefs.teleprompterSpeed = next
        scheduleEnd()
    }

    func changeFontSize(by steps: Int) {
        let sizes = Self.fontSizes
        let index = sizes.firstIndex { $0 >= prefs.teleprompterFontSize } ?? sizes.count - 1
        prefs.teleprompterFontSize = sizes[min(sizes.count - 1, max(0, index + steps))]
    }

    /// The script changed size: keep playing, and find the new end.
    func contentChanged(height: CGFloat) {
        contentHeight = height
        if baseOffset > maxOffset { baseOffset = maxOffset }
        scheduleEnd()
    }

    private func rebase() {
        guard isPlaying else { return }
        let now = Date()
        baseOffset = offset(at: now)
        playStart = now
    }

    private func scheduleEnd() {
        endTask?.cancel()
        guard isPlaying, speed > 0, contentHeight > 0 else { return }
        let left = Double((maxOffset - offset(at: Date())) / speed)
        endTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(max(0, left) + 0.05))
            guard !Task.isCancelled, let self else { return }
            self.pause()
        }
    }
}
