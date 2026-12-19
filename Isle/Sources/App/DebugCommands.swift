#if DEBUG
import AppKit

/// Debug builds take commands from scripts/islectl.sh, to preview each
/// notch state without pressing keys or plugging things in.
final class DebugCommands {
    private let model: NotchModel
    private let recorder: ScreenTimeRecorder
    private var observer: NSObjectProtocol?
    /// The centered launcher, for "center [screen] [query…]".
    var center: CenterLauncherController?

    init(model: NotchModel, recorder: ScreenTimeRecorder) {
        self.model = model
        self.recorder = recorder
        observer = DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("com.gbwang.isle.debug"), object: nil, queue: .main
        ) { [weak self] notification in
            let command = notification.object as? String ?? ""
            MainActor.assumeIsolated { self?.run(command) }
        }
    }

    private func run(_ command: String) {
        // "connect <server> <token>": screen time against a local btd (not through islectl.sh).
        let words = command.split(separator: " ").map(String.init)
        if words.count == 3, words[0] == "connect" {
            Task { await recorder.connect(server: words[1], token: words[2]) }
            return
        }
        // "launcher [screen] [query…]": the launcher on a screen, with something typed.
        if words.first == "launcher" {
            let screen = words.count > 1 ? LauncherScreen(rawValue: words[1]) : nil
            model.showLauncher(screen ?? .root)
            let rest = words.dropFirst(screen == nil ? 1 : 2).joined(separator: " ")
            if !rest.isEmpty { model.launcher.query = rest }
            return
        }
        // "center [screen] [query…]": the centered launcher, the same way.
        if words.first == "center" {
            let screen = words.count > 1 ? LauncherScreen(rawValue: words[1]) : nil
            center?.show(screen ?? .root)
            let rest = words.dropFirst(screen == nil ? 1 : 2).joined(separator: " ")
            if !rest.isEmpty { model.launcher.query = rest }
            return
        }
        switch command {
        case "center-hide": center?.hide()
        case "launcher-down": model.launcher.move(.down)
        case "launcher-up": model.launcher.move(.up)
        case "launcher-enter": model.launcher.activate(command: false, option: false)
        case "disconnect": recorder.disconnect()
        case "open":
            model.isPinnedOpen = true
            model.open()
        case "close":
            model.isPinnedOpen = false
            model.close()
        case "volume": model.show(.hud(.volume))
        case "brightness":
            model.brightness.refresh()
            model.show(.hud(.brightness))
        case "bt":
            model.show(.bluetooth(BluetoothActivity(
                name: "AirPods Pro", symbol: SymbolName.first("airpods.pro", "airpodspro"), connected: true, battery: 82
            )), for: 3)
        case "bt-off":
            model.show(.bluetooth(BluetoothActivity(
                name: "AirPods Pro", symbol: SymbolName.first("airpods.pro", "airpodspro"), connected: false, battery: nil
            )), for: 3)
        case "charging": model.show(.power(.charging), for: 3)
        case "low": model.show(.power(.lowBattery), for: 3)
        case "tab-media": model.tab = .media
        case "tab-devices": model.tab = .devices
        case "tab-batteries": model.tab = .devices
        case "tab-calendar": model.tab = .calendar
        case "tab-full-calendar": model.tab = .fullCalendar
        case "calendar-day": model.calendar.browser.mode = .day
        case "calendar-five": model.calendar.browser.mode = .fiveDay
        case "calendar-week": model.calendar.browser.mode = .week
        case "calendar-month": model.calendar.browser.mode = .month
        case "calendar-next": model.calendar.browser.step(1)
        case "calendar-previous": model.calendar.browser.step(-1)
        case "calendar-today": model.calendar.browser.today()
        case "tab-downloads": model.tab = .downloads
        case "tab-timers": model.tab = .timers
        case "tab-mirror": model.tab = .mirror
        case "tab-teleprompter": model.tab = .teleprompter
        case "teleprompter-play": model.teleprompter.toggle()
        // A Pomodoro or countdown 5 seconds from done, a stopwatch at 1:23, a reminder to drink.
        case "pomodoro", "countdown", "stopwatch", "water": model.timers.preview(command)
        case "download": model.downloads.preview("start")
        case "download-done": model.downloads.preview("done")
        case "download-off": model.downloads.preview("off")
        case "download-probe": model.downloads.probe()
        // The front app's menus ending 31 points short of the notch, like a long
        // menu bar; right at the notch; and back to reading the real ones.
        case "menus-long": model.menuBar.simulatedEnd = model.geometry.notchLeft - 31
        case "menus-full": model.menuBar.simulatedEnd = model.geometry.notchLeft
        case "menus-real": model.menuBar.simulatedEnd = nil
        default: break
        }
    }
}
#endif
