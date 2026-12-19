import AppKit
import SwiftUI

enum NotchTab: Equatable {
    /// The Mac's battery and the Bluetooth devices, with theirs.
    case media, devices, downloads, timers
    /// The camera, with a ring light; and a script scrolling under the camera.
    case mirror, teleprompter
    /// btd's day list; the calendar button again opens `fullCalendar`.
    case calendar, fullCalendar
    /// Search over apps, files, the clipboard, emoji and btd; it takes the keyboard.
    case launcher
}

enum HUDKind: Equatable {
    case volume, brightness
}

struct BluetoothActivity: Equatable {
    var name: String
    var symbol: String
    var connected: Bool
    var battery: Int?
}

enum PowerActivity: Equatable {
    case charging, lowBattery
}

struct DownloadActivity: Equatable {
    var filename: String
}

/// Something brief the closed notch shows on its sides, like a volume change.
enum Activity: Equatable {
    case hud(HUDKind)
    case bluetooth(BluetoothActivity)
    case power(PowerActivity)
    case download(DownloadActivity)
    case timer(TimerAlert)

    /// Activities with the same key update in place instead of animating in again.
    var key: String {
        switch self {
        case .hud(.volume): "hud-volume"
        case .hud(.brightness): "hud-brightness"
        case .bluetooth: "bluetooth"
        case .power: "power"
        case .download: "download"
        case .timer: "timer"
        }
    }
}

enum NotchPresentation: Equatable {
    /// Matches the physical notch: nothing to see.
    case idle
    /// Now playing, on the closed notch's sides.
    case live
    /// A download running in Ardia, in place of now playing.
    case downloading
    /// A Pomodoro, countdown or stopwatch running, in place of now playing.
    case timing
    case peek(Activity)
    case open

    var key: String {
        switch self {
        case .idle: "idle"
        case .live: "live"
        case .downloading: "downloading"
        case .timing: "timing"
        case .open: "open"
        case .peek(let activity): activity.key
        }
    }
}

struct NotchMetrics: Equatable {
    var size: CGSize
    var topRadius: CGFloat
    var bottomRadius: CGFloat
}

/// How now playing and downloads lay out in a closed-notch wing, which
/// narrows when the front app's menus come close to the notch: first the
/// margins tighten, then the artwork shrinks, and below a legible size the
/// wings don't show at all.
struct WingFit {
    /// From the wing's outer edge to the artwork or icon.
    var inset: CGFloat
    /// The artwork or icon, square, and the width of what sits on the other side.
    var content: CGFloat

    private static let minimumInset: CGFloat = 8
    private static let minimumNotchGap: CGFloat = 4
    private static let minimumContent: CGFloat = 15

    static func fullContent(height: CGFloat) -> CGFloat { max(16, height - 12) }

    init(wing: CGFloat, height: CGFloat) {
        let full = Self.fullContent(height: height)
        // A full-width wing has 12 points outside the artwork and 10 inside;
        // both shrink together to the minimums before the artwork does.
        let slack = wing - full
        let tight = Self.minimumInset + Self.minimumNotchGap
        inset = Self.minimumInset + min(max(slack - tight, 0), 10) * 0.4
        content = min(full, wing - tight)
    }

    static func fits(_ wing: CGFloat, height: CGFloat) -> Bool {
        WingFit(wing: wing, height: height).content >= min(minimumContent, fullContent(height: height))
    }
}

/// The size of the notch on the chosen screen. Screens without one get a
/// pill of similar size that only shows while it has something to say.
struct NotchGeometry: Equatable {
    var notchSize: CGSize
    var hasNotch: Bool
    var screenWidth: CGFloat
    var screenHeight: CGFloat = 982

    static let fallback = NotchGeometry(notchSize: CGSize(width: 190, height: 32), hasNotch: false, screenWidth: 1512)

    init(notchSize: CGSize, hasNotch: Bool, screenWidth: CGFloat, screenHeight: CGFloat = 982) {
        self.notchSize = notchSize
        self.hasNotch = hasNotch
        self.screenWidth = screenWidth
        self.screenHeight = screenHeight
    }

    /// Where the notch starts, in points from the left of its screen.
    var notchLeft: CGFloat { (screenWidth - notchSize.width) / 2 }

    init(screen: NSScreen) {
        screenWidth = screen.frame.width
        screenHeight = screen.frame.height
        let top = screen.safeAreaInsets.top
        if top > 0, let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea {
            notchSize = CGSize(width: screen.frame.width - left.width - right.width, height: top)
            hasNotch = true
        } else {
            let menuBar = screen.frame.maxY - screen.visibleFrame.maxY
            notchSize = CGSize(width: 190, height: menuBar > 20 ? menuBar : 24)
            hasNotch = false
        }
    }
}

@Observable
final class NotchModel {
    let prefs: Preferences
    let volume: VolumeController
    let brightness: BrightnessController
    let nowPlaying: NowPlaying
    let bluetooth: BluetoothMonitor
    let battery: BatteryMonitor
    let downloads: ArdiaDownloads
    let menuBar: MenuBarSpace
    let calendar: BtdCalendar
    let timers: FocusTimers
    let camera: CameraMirror
    let teleprompter: Teleprompter
    let launcher: LauncherModel

    var geometry = NotchGeometry.fallback
    var tab = NotchTab.media
    private(set) var isOpen = false
    private(set) var activity: Activity?
    /// Keeps the notch open when the pointer leaves (debug previews).
    @ObservationIgnored var isPinnedOpen = false

    @ObservationIgnored var openSettings: () -> Void = {}
    @ObservationIgnored var openSettingsPane: (SettingsPane) -> Void = { _ in }
    @ObservationIgnored private var dismissTask: Task<Void, Never>?
    /// The tab to go back to when the launcher closes.
    @ObservationIgnored private var tabBeforeLauncher = NotchTab.media

    init(
        prefs: Preferences, volume: VolumeController, brightness: BrightnessController,
        nowPlaying: NowPlaying, bluetooth: BluetoothMonitor, battery: BatteryMonitor,
        downloads: ArdiaDownloads, menuBar: MenuBarSpace, calendar: BtdCalendar, timers: FocusTimers,
        camera: CameraMirror, teleprompter: Teleprompter, launcher: LauncherModel
    ) {
        self.prefs = prefs
        self.volume = volume
        self.brightness = brightness
        self.nowPlaying = nowPlaying
        self.bluetooth = bluetooth
        self.battery = battery
        self.downloads = downloads
        self.menuBar = menuBar
        self.calendar = calendar
        self.timers = timers
        self.camera = camera
        self.teleprompter = teleprompter
        self.launcher = launcher
    }

    /// The tab to show: Downloads goes back to the player once its list empties, and
    /// the calendar while it's switched off.
    var visibleTab: NotchTab {
        if tab == .downloads && downloads.items.isEmpty { return .media }
        if (tab == .calendar || tab == .fullCalendar) && !prefs.showCalendar { return .media }
        if tab == .timers && !prefs.showTimers { return .media }
        if tab == .mirror && !prefs.showMirror { return .media }
        if tab == .teleprompter && !prefs.showTeleprompter { return .media }
        if tab == .launcher && !prefs.showLauncher { return .media }
        return tab
    }

    /// The calendar button: the day list, then the full calendar, then the list again.
    /// The mirror, and a teleprompter while it plays, stay open when the pointer leaves:
    /// you look at the camera, not the notch. Esc closes them.
    var holdsOpen: Bool {
        guard isOpen else { return false }
        return visibleTab == .mirror || visibleTab == .launcher || (visibleTab == .teleprompter && teleprompter.isPlaying)
    }

    func toggleCalendar() {
        tab = visibleTab == .calendar ? .fullCalendar : .calendar
    }

    var presentation: NotchPresentation {
        if isOpen { return .open }
        if let activity { return .peek(activity) }
        if wantsDownloading, WingFit.fits(downloadWing, height: geometry.notchSize.height) { return .downloading }
        if wantsTiming, WingFit.fits(timerWing, height: geometry.notchSize.height) { return .timing }
        if wantsLive, WingFit.fits(liveWing, height: geometry.notchSize.height) { return .live }
        return .idle
    }

    private var wantsDownloading: Bool { prefs.showDownloads && !downloads.active.isEmpty }
    private var wantsLive: Bool { prefs.showLiveActivity && nowPlaying.isLiveActive }
    private var wantsTiming: Bool { prefs.showTimers && prefs.showTimerInClosedNotch && timers.isAnyRunning }

    /// Whether the closed notch would show something lasting that the front
    /// app's menus can crowd.
    var showsLastingWings: Bool { !isOpen && (wantsDownloading || wantsTiming || wantsLive) }

    /// Kept clear between the front app's last menu title and the wings.
    /// Titles carry about 10 points of padding of their own, so with the wing's
    /// inset the artwork ends up about as far from the last title as titles
    /// are from each other.
    static let menuGap: CGFloat = 2

    /// How wide a lasting wing may grow before it crowds the front app's menus.
    /// Peeks and the open notch are brief, so they cover the menus for a moment.
    var wingRoom: CGFloat {
        let notchLeft = geometry.notchLeft
        // macOS hides titles that would reach under a physical notch.
        let spans = geometry.hasNotch
            ? menuBar.titleSpans.filter { $0.lowerBound < notchLeft }
            : menuBar.titleSpans
        guard let end = spans.map(\.upperBound).max() else { return .infinity }
        return notchLeft - end - Self.menuGap
    }

    var liveWing: CGFloat { min(geometry.notchSize.height + 10, wingRoom) }
    var downloadWing: CGFloat { min(Self.fullDownloadWing(height: geometry.notchSize.height), wingRoom) }

    /// Room for the time ("24:13", "1:02:03") beside the notch.
    var timerWing: CGFloat { min(geometry.notchSize.height + 30, wingRoom) }

    static func fullDownloadWing(height: CGFloat) -> CGFloat { height + 34 }

    var metrics: NotchMetrics { metrics(for: presentation) }

    /// The full calendar: as much of the screen as a calendar needs, leaving the menu
    /// bar's ends and the Dock clear. The largest the notch ever gets.
    var fullCalendarSize: CGSize {
        CGSize(width: min(max(geometry.screenWidth - 140, 760), 1260),
               height: min(max(geometry.screenHeight - 110, 480), 780))
    }

    func metrics(for presentation: NotchPresentation) -> NotchMetrics {
        let notch = geometry.notchSize
        switch presentation {
        case .idle:
            return NotchMetrics(size: notch, topRadius: 6, bottomRadius: 10)
        case .live:
            return closed(wing: liveWing)
        case .downloading:
            return closed(wing: downloadWing)
        case .timing:
            return closed(wing: timerWing)
        case .peek(.hud):
            return closed(wing: prefs.hudShowsPercentage ? 100 : 80)
        case .peek(.bluetooth):
            return closed(wing: 124)
        case .peek(.power):
            return closed(wing: 104)
        case .peek(.download):
            return closed(wing: 132)
        case .peek(.timer):
            return closed(wing: 128)
        case .open:
            switch visibleTab {
            case .calendar:
                // Tall enough to list a good stretch of the day's events and work items
                // without scrolling; never taller than the full calendar.
                return NotchMetrics(
                    size: CGSize(width: max(notch.width + 540, 720),
                                 height: min(notch.height + 440, fullCalendarSize.height)),
                    topRadius: 10, bottomRadius: 26
                )
            case .fullCalendar:
                return NotchMetrics(size: fullCalendarSize, topRadius: 10, bottomRadius: 28)
            case .launcher:
                return NotchMetrics(
                    size: CGSize(width: max(notch.width + 560, 760), height: min(notch.height + 430, fullCalendarSize.height)),
                    topRadius: 10, bottomRadius: 26
                )
            case .timers:
                return NotchMetrics(
                    size: CGSize(width: max(notch.width + 420, 600), height: notch.height + 156),
                    topRadius: 10, bottomRadius: 26
                )
            case .mirror:
                // Room for a 16:9 picture under the header, with a ring around it.
                return NotchMetrics(
                    size: CGSize(width: max(notch.width + 420, 600), height: notch.height + 330),
                    topRadius: 10, bottomRadius: 30
                )
            case .teleprompter:
                return NotchMetrics(
                    size: CGSize(width: max(notch.width + 460, 640), height: notch.height + 230),
                    topRadius: 10, bottomRadius: 26
                )
            case .devices:
                // The battery card beside two columns of devices.
                return NotchMetrics(
                    size: CGSize(width: max(notch.width + 480, 680), height: notch.height + 168),
                    topRadius: 10, bottomRadius: 26
                )
            default:
                return NotchMetrics(
                    size: CGSize(width: max(notch.width + 420, 600), height: notch.height + 136),
                    topRadius: 10, bottomRadius: 26
                )
            }
        }
    }

    private func closed(wing: CGFloat) -> NotchMetrics {
        let notch = geometry.notchSize
        return NotchMetrics(
            size: CGSize(width: notch.width + wing * 2, height: notch.height),
            topRadius: 6, bottomRadius: min(14, notch.height / 2.4)
        )
    }

    /// Shows an activity on the closed notch for a moment. Showing the same
    /// kind again (another volume step) keeps it up and restarts the timer.
    func show(_ activity: Activity, for duration: TimeInterval = 1.6) {
        guard !isOpen else { return }
        self.activity = activity
        dismissTask?.cancel()
        dismissTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(duration))
            guard !Task.isCancelled else { return }
            self?.activity = nil
        }
    }

    /// Replaces the activity on screen if it is the same kind, without restarting its timer.
    func update(_ activity: Activity) {
        guard let current = self.activity, current.key == activity.key else { return }
        self.activity = activity
    }

    func open() {
        guard !isOpen else { return }
        dismissTask?.cancel()
        activity = nil
        isOpen = true
        if prefs.haptics {
            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        }
    }

    /// Opens the notch on the launcher, at the root search or one of its screens.
    func showLauncher(_ screen: LauncherScreen = .root) {
        guard prefs.showLauncher else { return }
        willShowLauncher()
        if tab != .launcher { tabBeforeLauncher = tab == .fullCalendar ? .calendar : tab }
        launcher.prepare(screen)
        tab = .launcher
        open()
    }

    var showsLauncher: Bool { isOpen && visibleTab == .launcher }

    /// Called as the notch's launcher shows, so the centered one (same model) puts itself away.
    @ObservationIgnored var willShowLauncher: () -> Void = {}

    func close() {
        isOpen = false
        if tab == .launcher {
            tab = tabBeforeLauncher
            launcher.hidden()
        }
        // The full calendar is for the moment; the notch opens to the day list again, on today.
        if tab == .fullCalendar { tab = .calendar }
        teleprompter.pause()
        calendar.browser.reset()
    }
}
