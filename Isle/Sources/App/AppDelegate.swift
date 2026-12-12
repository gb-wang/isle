import AppKit
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let prefs = Preferences.shared
    private var model: NotchModel?
    private var notch: NotchController?
    private var systemHUD: SystemHUD?
    private var settings: SettingsWindowController?
    private let recorder = ScreenTimeRecorder()
    private let statusItem = StatusItemController()
    #if DEBUG
    private var debugCommands: DebugCommands?
    #endif

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.mainMenu = Self.editMenu()
        let volume = VolumeController()
        let brightness = BrightnessController()
        let nowPlaying = NowPlaying(prefs: prefs)
        let bluetooth = BluetoothMonitor()
        let battery = BatteryMonitor(prefs: prefs)
        let downloads = ArdiaDownloads()
        let menuBar = MenuBarSpace()
        let calendar = Self.makeCalendar()
        let timers = FocusTimers(prefs: prefs)
        let camera = CameraMirror()
        let teleprompter = Teleprompter(prefs: prefs)
        let model = NotchModel(
            prefs: prefs, volume: volume, brightness: brightness,
            nowPlaying: nowPlaying, bluetooth: bluetooth, battery: battery, downloads: downloads,
            menuBar: menuBar, calendar: calendar, timers: timers,
            camera: camera, teleprompter: teleprompter
        )
        menuBar.isNeeded = { [weak model] in model?.showsLastingWings ?? false }
        let systemHUD = SystemHUD(model: model)
        let settings = SettingsWindowController(model: model, systemHUD: systemHUD, recorder: recorder)
        self.model = model
        self.systemHUD = systemHUD
        self.settings = settings

        model.openSettings = { [weak settings] in settings?.show() }
        model.openSettingsPane = { [weak settings] pane in settings?.show(pane) }
        // isle://screen-time, which btd's menu bar opens in place of btd Recorder.
        NSAppleEventManager.shared().setEventHandler(
            self, andSelector: #selector(handleURL(_:reply:)),
            forEventClass: AEEventClass(kInternetEventClass), andEventID: AEEventID(kAEGetURL)
        )
        statusItem.onOpenSettings = { [weak settings] in settings?.show() }
        notch = NotchController(model: model)

        // Volume changes made elsewhere: Control Center, a keyboard Isle isn't
        // intercepting, AirPods. Key presses Isle handles itself call show() too.
        volume.onChange = { [weak model] in
            guard let model, model.prefs.showVolumeHUD else { return }
            model.show(.hud(.volume))
        }
        bluetooth.onEvent = { [weak model] activity, isUpdate in
            guard let model, model.prefs.showBluetoothActivity else { return }
            if isUpdate {
                model.update(.bluetooth(activity))
            } else {
                model.show(.bluetooth(activity), for: 3)
            }
        }
        battery.onEvent = { [weak model] event in
            guard let model else { return }
            switch event {
            case .charging where model.prefs.showChargingActivity:
                model.show(.power(.charging), for: 3)
            case .lowBattery where model.prefs.showLowBatteryAlert:
                model.show(.power(.lowBattery), for: 4)
            default:
                break
            }
        }

        // A new download: opening the notch shows the downloads. Not while it's open,
        // so the tab doesn't change under the pointer.
        downloads.onStart = { [weak model] in
            guard let model, !model.isOpen else { return }
            model.tab = .downloads
        }
        downloads.onFinish = { [weak model] item in
            guard let model else { return }
            if !model.isOpen { model.tab = .downloads }
            model.show(.download(DownloadActivity(filename: item.filename)), for: 3)
        }

        // A timer ending or a reminder to drink: say so on the closed notch, and open
        // to it. Not while it's open, so the tab doesn't change under the pointer.
        timers.onAlert = { [weak model] alert in
            guard let model, model.prefs.showTimers, !model.isOpen else { return }
            model.tab = .timers
            switch alert {
            case .phaseDone: model.timers.mode = .pomodoro
            case .countdownDone: model.timers.mode = .countdown
            case .drink: model.timers.mode = .water
            }
            model.show(.timer(alert), for: 5)
        }

        nowPlaying.start()
        bluetooth.start()
        battery.start()
        downloads.isEnabled = prefs.showDownloads
        downloads.start()
        menuBar.start()
        recorder.start()
        calendar.start()
        timers.start()

        prefs.onChange = { [weak self] in self?.applyPreferences() }
        applyPreferences()

        #if DEBUG
        debugCommands = DebugCommands(model: model, recorder: recorder)
        // UI tests: the synthetic calendar, with the notch held open on it.
        if Self.arguments.contains("--ui-test") {
            model.tab = .calendar
            model.isPinnedOpen = true
            model.open()
            // XCTest waits for the app it launched to come forward.
            NSApp.activate()
            return
        }
        #endif

        if !prefs.hasCompletedSetup {
            prefs.hasCompletedSetup = true
            settings.show()
        }
    }

    private static let arguments = ProcessInfo.processInfo.arguments

    /// btd's calendar, or in a development build with `--preview-calendar` or
    /// `--ui-test`, a synthetic week that reads no account.
    private static func makeCalendar() -> BtdCalendar {
        #if DEBUG
        if arguments.contains("--preview-calendar") || arguments.contains("--ui-test") {
            return CalendarPreview.make()
        }
        #endif
        return BtdCalendar()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        settings?.show()
        return false
    }

    func applicationWillTerminate(_ notification: Notification) {
        model?.nowPlaying.stop()
        model?.calendar.stop()
        model?.timers.stop()
        recorder.stop()
    }

    @objc private func handleURL(_ event: NSAppleEventDescriptor, reply: NSAppleEventDescriptor) {
        guard let text = event.paramDescriptor(forKeyword: keyDirectObject)?.stringValue,
              let url = URL(string: text) else { return }
        switch url.host() {
        case "screen-time": settings?.show(.screenTime)
        case "calendar": settings?.show(.calendar)
        case "teleprompter", "mirror": settings?.show(.mirror)
        default: settings?.show()
        }
    }

    private func applyPreferences() {
        statusItem.setVisible(prefs.showMenuBarIcon)
        notch?.setHiddenFromScreenCapture(prefs.hideFromScreenCapture)
        systemHUD?.update()
        model?.nowPlaying.preferencesChanged()
        model?.downloads.isEnabled = prefs.showDownloads
        model?.timers.preferencesChanged()
    }

    /// Isle shows no menu bar, but text fields (the btd token) find Paste, Copy, Cut,
    /// Undo and Select All through the main menu's key equivalents, so it keeps one.
    private static func editMenu() -> NSMenu {
        let main = NSMenu()
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        let redo = edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        let item = NSMenuItem(title: "Edit", action: nil, keyEquivalent: "")
        item.submenu = edit
        main.addItem(item)
        return main
    }
}
