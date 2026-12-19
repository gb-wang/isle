import AppKit
import Observation

/// User settings, stored in UserDefaults.
@Observable
final class Preferences {
    static let shared = Preferences()

    /// Called after any setting changes.
    @ObservationIgnored var onChange: (() -> Void)?

    // General
    var showMenuBarIcon: Bool { didSet { save(showMenuBarIcon, "showMenuBarIcon") } }
    var openOnHover: Bool { didSet { save(openOnHover, "openOnHover") } }
    var haptics: Bool { didSet { save(haptics, "haptics") } }
    var hideFromScreenCapture: Bool { didSet { save(hideFromScreenCapture, "hideFromScreenCapture") } }

    // HUDs
    var replaceSystemHUD: Bool { didSet { save(replaceSystemHUD, "replaceSystemHUD") } }
    var showVolumeHUD: Bool { didSet { save(showVolumeHUD, "showVolumeHUD") } }
    var showBrightnessHUD: Bool { didSet { save(showBrightnessHUD, "showBrightnessHUD") } }
    var hudShowsPercentage: Bool { didSet { save(hudShowsPercentage, "hudShowsPercentage") } }

    // Media
    var showLiveActivity: Bool { didSet { save(showLiveActivity, "showLiveActivity") } }
    /// Seconds the closed-notch player stays after pausing. 0 hides it at once, -1 keeps it.
    var pausedLinger: Int { didSet { save(pausedLinger, "pausedLinger") } }
    var tintFromArtwork: Bool { didSet { save(tintFromArtwork, "tintFromArtwork") } }
    var showDownloads: Bool { didSet { save(showDownloads, "showDownloads") } }
    /// btd's work items and calendar in the open notch.
    var showCalendar: Bool { didSet { save(showCalendar, "showCalendar") } }

    // Devices and battery
    var showBluetoothActivity: Bool { didSet { save(showBluetoothActivity, "showBluetoothActivity") } }
    var showChargingActivity: Bool { didSet { save(showChargingActivity, "showChargingActivity") } }
    var showLowBatteryAlert: Bool { didSet { save(showLowBatteryAlert, "showLowBatteryAlert") } }
    var lowBatteryThreshold: Int { didSet { save(lowBatteryThreshold, "lowBatteryThreshold") } }

    // Timers
    /// The Timers tab, and a running timer on the closed notch.
    var showTimers: Bool { didSet { save(showTimers, "showTimers") } }
    var showTimerInClosedNotch: Bool { didSet { save(showTimerInClosedNotch, "showTimerInClosedNotch") } }
    var timerSound: Bool { didSet { save(timerSound, "timerSound") } }
    var pomodoroFocusMinutes: Int { didSet { save(pomodoroFocusMinutes, "pomodoroFocusMinutes") } }
    var pomodoroShortBreakMinutes: Int { didSet { save(pomodoroShortBreakMinutes, "pomodoroShortBreakMinutes") } }
    var pomodoroLongBreakMinutes: Int { didSet { save(pomodoroLongBreakMinutes, "pomodoroLongBreakMinutes") } }
    var pomodoroLongBreakEvery: Int { didSet { save(pomodoroLongBreakEvery, "pomodoroLongBreakEvery") } }
    /// The next phase starts by itself when one ends.
    var pomodoroAutoStart: Bool { didSet { save(pomodoroAutoStart, "pomodoroAutoStart") } }
    /// The countdown's length, kept for next time.
    var lastCountdownSeconds: Int { didSet { save(lastCountdownSeconds, "lastCountdownSeconds") } }
    /// Glasses a day.
    var waterGoal: Int { didSet { save(waterGoal, "waterGoal") } }
    var waterGlassML: Int { didSet { save(waterGlassML, "waterGlassML") } }
    /// Minutes between reminders to drink; 0 turns them off.
    var waterReminderMinutes: Int { didSet { save(waterReminderMinutes, "waterReminderMinutes") } }

    // Mirror and teleprompter
    var showMirror: Bool { didSet { save(showMirror, "showMirror") } }
    /// The preview as a mirror shows you, not as the camera sees you.
    var mirrorFlip: Bool { didSet { save(mirrorFlip, "mirrorFlip") } }
    var ringLight: Bool { didSet { save(ringLight, "ringLight") } }
    /// 0.2 to 1.
    var ringLightBrightness: Double { didSet { save(ringLightBrightness, "ringLightBrightness") } }
    /// 0 cool white to 1 warm.
    var ringLightWarmth: Double { didSet { save(ringLightWarmth, "ringLightWarmth") } }
    var showTeleprompter: Bool { didSet { save(showTeleprompter, "showTeleprompter") } }
    var teleprompterScript: String { didSet { save(teleprompterScript, "teleprompterScript") } }
    /// Points a second.
    var teleprompterSpeed: Int { didSet { save(teleprompterSpeed, "teleprompterSpeed") } }
    var teleprompterFontSize: Int { didSet { save(teleprompterFontSize, "teleprompterFontSize") } }
    /// Mirrored text, for a beam-splitter teleprompter glass.
    var teleprompterFlip: Bool { didSet { save(teleprompterFlip, "teleprompterFlip") } }

    static let sampleScript = """
    Write your script in Settings › Mirror & Teleprompter, or press the pencil below.

    It scrolls up right under the camera, so your eyes stay close to the lens while you read. Press play to start, drag the text to move it, and change the speed and size with the buttons.

    Esc puts it away.
    """

    // Launcher
    /// The search in the notch: apps, files, clipboard, emoji, btd's todos, calendar and mail.
    var showLauncher: Bool { didSet { save(showLauncher, "showLauncher") } }
    var launcherShortcut: String { didSet { save(launcherShortcut, "launcherShortcut") } }
    var clipboardShortcut: String { didSet { save(clipboardShortcut, "clipboardShortcut") } }
    var emojiShortcut: String { didSet { save(emojiShortcut, "emojiShortcut") } }
    /// The same search in the middle of the screen, bigger, with a preview; "off" for none.
    var centerLauncherShortcut: String { didSet { save(centerLauncherShortcut, "centerLauncherShortcut") } }
    /// The Clipboard History and Emoji shortcuts open the centered launcher, not the notch.
    var screenShortcutsInCenter: Bool { didSet { save(screenShortcutsInCenter, "screenShortcutsInCenter") } }
    /// Settings is recording a shortcut, so Isle's own let go of their keys until it's done.
    @ObservationIgnored var isRecordingShortcut = false { didSet { onChange?() } }
    /// Keep what's copied, for Clipboard History.
    var clipboardHistory: Bool { didSet { save(clipboardHistory, "clipboardHistory") } }
    /// How many copies Clipboard History keeps.
    var clipboardLimit: Int { didSet { save(clipboardLimit, "clipboardLimit") } }
    /// The root search lists matching files too.
    var launcherSearchesFiles: Bool { didSet { save(launcherSearchesFiles, "launcherSearchesFiles") } }
    /// The btd project new todos go to, by id; nil for the first.
    var launcherTodoProject: String? { didSet { save(launcherTodoProject ?? "", "launcherTodoProject") } }

    var pomodoroLengths: PomodoroLengths {
        PomodoroLengths(
            focus: TimeInterval(pomodoroFocusMinutes * 60),
            shortBreak: TimeInterval(pomodoroShortBreakMinutes * 60),
            longBreak: TimeInterval(pomodoroLongBreakMinutes * 60),
            longBreakEvery: pomodoroLongBreakEvery
        )
    }

    var hasCompletedSetup: Bool { didSet { save(hasCompletedSetup, "hasCompletedSetup") } }

    private init() {
        let d = UserDefaults.standard
        showMenuBarIcon = d.object(forKey: "showMenuBarIcon") as? Bool ?? false
        openOnHover = d.object(forKey: "openOnHover") as? Bool ?? true
        haptics = d.object(forKey: "haptics") as? Bool ?? true
        hideFromScreenCapture = d.object(forKey: "hideFromScreenCapture") as? Bool ?? false
        replaceSystemHUD = d.object(forKey: "replaceSystemHUD") as? Bool ?? true
        showVolumeHUD = d.object(forKey: "showVolumeHUD") as? Bool ?? true
        showBrightnessHUD = d.object(forKey: "showBrightnessHUD") as? Bool ?? true
        hudShowsPercentage = d.object(forKey: "hudShowsPercentage") as? Bool ?? false
        showLiveActivity = d.object(forKey: "showLiveActivity") as? Bool ?? true
        pausedLinger = d.object(forKey: "pausedLinger") as? Int ?? 15
        tintFromArtwork = d.object(forKey: "tintFromArtwork") as? Bool ?? true
        showDownloads = d.object(forKey: "showDownloads") as? Bool ?? true
        showCalendar = d.object(forKey: "showCalendar") as? Bool ?? true
        showBluetoothActivity = d.object(forKey: "showBluetoothActivity") as? Bool ?? true
        showChargingActivity = d.object(forKey: "showChargingActivity") as? Bool ?? true
        showLowBatteryAlert = d.object(forKey: "showLowBatteryAlert") as? Bool ?? true
        lowBatteryThreshold = d.object(forKey: "lowBatteryThreshold") as? Int ?? 20
        showTimers = d.object(forKey: "showTimers") as? Bool ?? true
        showTimerInClosedNotch = d.object(forKey: "showTimerInClosedNotch") as? Bool ?? true
        timerSound = d.object(forKey: "timerSound") as? Bool ?? true
        pomodoroFocusMinutes = d.object(forKey: "pomodoroFocusMinutes") as? Int ?? 25
        pomodoroShortBreakMinutes = d.object(forKey: "pomodoroShortBreakMinutes") as? Int ?? 5
        pomodoroLongBreakMinutes = d.object(forKey: "pomodoroLongBreakMinutes") as? Int ?? 15
        pomodoroLongBreakEvery = d.object(forKey: "pomodoroLongBreakEvery") as? Int ?? 4
        pomodoroAutoStart = d.object(forKey: "pomodoroAutoStart") as? Bool ?? false
        lastCountdownSeconds = d.object(forKey: "lastCountdownSeconds") as? Int ?? 5 * 60
        waterGoal = d.object(forKey: "waterGoal") as? Int ?? 8
        waterGlassML = d.object(forKey: "waterGlassML") as? Int ?? 250
        waterReminderMinutes = d.object(forKey: "waterReminderMinutes") as? Int ?? 60
        showMirror = d.object(forKey: "showMirror") as? Bool ?? true
        mirrorFlip = d.object(forKey: "mirrorFlip") as? Bool ?? true
        ringLight = d.object(forKey: "ringLight") as? Bool ?? false
        ringLightBrightness = d.object(forKey: "ringLightBrightness") as? Double ?? 0.9
        ringLightWarmth = d.object(forKey: "ringLightWarmth") as? Double ?? 0.35
        showTeleprompter = d.object(forKey: "showTeleprompter") as? Bool ?? true
        teleprompterScript = d.string(forKey: "teleprompterScript") ?? Self.sampleScript
        teleprompterSpeed = d.object(forKey: "teleprompterSpeed") as? Int ?? 30
        teleprompterFontSize = d.object(forKey: "teleprompterFontSize") as? Int ?? 22
        teleprompterFlip = d.object(forKey: "teleprompterFlip") as? Bool ?? false
        showLauncher = d.object(forKey: "showLauncher") as? Bool ?? true
        launcherShortcut = d.string(forKey: "launcherShortcut") ?? LauncherShortcut.optionSpace.rawValue
        clipboardShortcut = d.string(forKey: "clipboardShortcut") ?? LauncherShortcut.optionCommandV.rawValue
        emojiShortcut = d.string(forKey: "emojiShortcut") ?? LauncherShortcut.off.rawValue
        centerLauncherShortcut = d.string(forKey: "centerLauncherShortcut") ?? LauncherShortcut.commandSpace.rawValue
        screenShortcutsInCenter = d.object(forKey: "screenShortcutsInCenter") as? Bool ?? true
        clipboardHistory = d.object(forKey: "clipboardHistory") as? Bool ?? true
        clipboardLimit = d.object(forKey: "clipboardLimit") as? Int ?? ClipboardHistory.defaultLimit
        launcherSearchesFiles = d.object(forKey: "launcherSearchesFiles") as? Bool ?? true
        launcherTodoProject = d.string(forKey: "launcherTodoProject").flatMap { $0.isEmpty ? nil : $0 }
        hasCompletedSetup = d.bool(forKey: "hasCompletedSetup")
    }

    /// Whether the centered launcher has a shortcut.
    var showsCenterLauncher: Bool { HotKeyCombo(setting: centerLauncherShortcut) != nil }
    /// Where the Clipboard History and Emoji shortcuts open: the center, as Settings asks, or
    /// whichever launcher is on when only one is.
    var screensOpenInCenter: Bool { showsCenterLauncher && (screenShortcutsInCenter || !showLauncher) }
    /// Either launcher is on, so the clipboard history is worth keeping.
    var anyLauncher: Bool { showLauncher || showsCenterLauncher }

    private func save(_ value: Any, _ key: String) {
        UserDefaults.standard.set(value, forKey: key)
        onChange?()
    }
}

enum AppInfo {
    static var name: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String ?? "Isle"
    }

    static var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
    }
}

/// Picks the first SF Symbol name this macOS version has.
enum SymbolName {
    private static var cache: [String: String] = [:]

    static func first(_ names: String...) -> String {
        let key = names.joined(separator: "|")
        if let hit = cache[key] { return hit }
        let found = names.first { NSImage(systemSymbolName: $0, accessibilityDescription: nil) != nil } ?? "circle.fill"
        cache[key] = found
        return found
    }
}
