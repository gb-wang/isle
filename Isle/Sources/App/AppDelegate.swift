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
        let volume = VolumeController()
        let brightness = BrightnessController()
        let nowPlaying = NowPlaying(prefs: prefs)
        let bluetooth = BluetoothMonitor()
        let battery = BatteryMonitor(prefs: prefs)
        let downloads = ArdiaDownloads()
        let menuBar = MenuBarSpace()
        let model = NotchModel(
            prefs: prefs, volume: volume, brightness: brightness,
            nowPlaying: nowPlaying, bluetooth: bluetooth, battery: battery, downloads: downloads,
            menuBar: menuBar
        )
        menuBar.isNeeded = { [weak model] in model?.showsLastingWings ?? false }
        let systemHUD = SystemHUD(model: model)
        let settings = SettingsWindowController(model: model, systemHUD: systemHUD, recorder: recorder)
        self.model = model
        self.systemHUD = systemHUD
        self.settings = settings

        model.openSettings = { [weak settings] in settings?.show() }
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

        nowPlaying.start()
        bluetooth.start()
        battery.start()
        downloads.isEnabled = prefs.showDownloads
        downloads.start()
        menuBar.start()
        recorder.start()

        prefs.onChange = { [weak self] in self?.applyPreferences() }
        applyPreferences()

        if !prefs.hasCompletedSetup {
            prefs.hasCompletedSetup = true
            settings.show()
        }

        #if DEBUG
        debugCommands = DebugCommands(model: model, recorder: recorder)
        #endif
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        settings?.show()
        return false
    }

    func applicationWillTerminate(_ notification: Notification) {
        model?.nowPlaying.stop()
        recorder.stop()
    }

    @objc private func handleURL(_ event: NSAppleEventDescriptor, reply: NSAppleEventDescriptor) {
        guard let text = event.paramDescriptor(forKeyword: keyDirectObject)?.stringValue,
              let url = URL(string: text) else { return }
        switch url.host() {
        case "screen-time": settings?.show(.screenTime)
        default: settings?.show()
        }
    }

    private func applyPreferences() {
        statusItem.setVisible(prefs.showMenuBarIcon)
        notch?.setHiddenFromScreenCapture(prefs.hideFromScreenCapture)
        systemHUD?.update()
        model?.nowPlaying.preferencesChanged()
        model?.downloads.isEnabled = prefs.showDownloads
    }
}
