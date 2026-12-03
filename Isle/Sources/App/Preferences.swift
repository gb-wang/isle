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
        hasCompletedSetup = d.bool(forKey: "hasCompletedSetup")
    }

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
