import ServiceManagement
import SwiftUI

enum SettingsPane: String, CaseIterable, Identifiable {
    case general, launcher, huds, media, devices, battery, calendar, timers, mirror, screenTime, about

    var id: Self { self }

    var title: String {
        switch self {
        case .general: "General"
        case .launcher: "Search & Clipboard"
        case .huds: "Volume & Brightness"
        case .media: "Media"
        case .devices: "Devices"
        case .battery: "Battery"
        case .calendar: "Calendar"
        case .timers: "Timers & Water"
        case .mirror: "Mirror & Teleprompter"
        case .screenTime: "Screen Time"
        case .about: "About"
        }
    }

    var symbol: String {
        switch self {
        case .general: "gearshape.fill"
        case .launcher: "magnifyingglass"
        case .huds: "speaker.wave.2.fill"
        case .media: "music.note"
        case .devices: "headphones"
        case .battery: "bolt.fill"
        case .calendar: "calendar"
        case .timers: "timer"
        case .mirror: "web.camera.fill"
        case .screenTime: "hourglass"
        case .about: "info"
        }
    }

    var tint: Color {
        switch self {
        case .general: .gray
        case .launcher: .cyan
        case .huds: .blue
        case .media: .pink
        case .devices: .indigo
        case .battery: .green
        case .calendar: .red
        case .timers: .orange
        case .mirror: .teal
        case .screenTime: .purple
        case .about: .secondary
        }
    }
}

/// The pane the settings window shows, so a link can open one.
@Observable
final class SettingsNavigation {
    var pane: SettingsPane? = .general
}

struct SettingsView: View {
    @Bindable var prefs: Preferences
    let model: NotchModel
    let systemHUD: SystemHUD
    let recorder: ScreenTimeRecorder
    let calendar: BtdCalendar
    @Bindable var navigation: SettingsNavigation

    var body: some View {
        let pane = navigation.pane
        NavigationSplitView {
            List(SettingsPane.allCases, selection: $navigation.pane) { pane in
                Label {
                    Text(pane.title)
                } icon: {
                    SettingsIcon(symbol: pane.symbol, tint: pane.tint)
                }
            }
            .navigationSplitViewColumnWidth(min: 190, ideal: 200, max: 240)
        } detail: {
            Form {
                switch pane ?? .general {
                case .general: GeneralPane(prefs: prefs, systemHUD: systemHUD)
                case .launcher: LauncherPane(prefs: prefs, launcher: model.launcher, systemHUD: systemHUD)
                case .huds: HUDPane(prefs: prefs, systemHUD: systemHUD)
                case .media: MediaPane(prefs: prefs, nowPlaying: model.nowPlaying)
                case .devices: DevicesPane(prefs: prefs, bluetooth: model.bluetooth)
                case .battery: BatteryPane(prefs: prefs, battery: model.battery)
                case .calendar: CalendarPane(prefs: prefs, calendar: calendar, recorder: recorder)
                case .timers: TimersPane(prefs: prefs)
                case .mirror: MirrorPane(prefs: prefs)
                case .screenTime: ScreenTimePane(recorder: recorder, systemHUD: systemHUD)
                case .about: AboutPane()
                }
            }
            .formStyle(.grouped)
            .navigationTitle((pane ?? .general).title)
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button("Quit \(AppInfo.name)") { NSApp.terminate(nil) }
                }
            }
        }
        .frame(minWidth: 660, minHeight: 460)
    }
}

private struct SettingsIcon: View {
    var symbol: String
    var tint: Color

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 10.5, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: 20, height: 20)
            .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(tint.gradient))
    }
}

struct PermissionRow: View {
    var title: String
    var detail: String
    var isGranted: Bool
    var grant: () -> Void
    var openSettings: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(detail)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if isGranted {
                Label("Allowed", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
            } else {
                Button("Open Settings", action: openSettings)
                Button("Allow…", action: grant)
                    .buttonStyle(.borderedProminent)
            }
        }
    }
}

// MARK: Panes

private struct GeneralPane: View {
    @Bindable var prefs: Preferences
    let systemHUD: SystemHUD
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled

    var body: some View {
        Section("Permissions") {
            PermissionRow(
                title: "Accessibility",
                detail: "Lets \(AppInfo.name) handle the volume and brightness keys, so the macOS indicator stays hidden.",
                isGranted: systemHUD.isAccessibilityTrusted,
                grant: { systemHUD.requestAccess() },
                openSettings: { systemHUD.openAccessibilitySettings() }
            )
        }
        Section("System") {
            Toggle("Launch at login", isOn: $launchAtLogin)
                .onChange(of: launchAtLogin) { _, enabled in
                    do {
                        if enabled {
                            try SMAppService.mainApp.register()
                        } else {
                            try SMAppService.mainApp.unregister()
                        }
                    } catch {
                        launchAtLogin = SMAppService.mainApp.status == .enabled
                    }
                }
            Toggle("Menu bar icon", isOn: $prefs.showMenuBarIcon)
            Toggle("Hide from screenshots and screen recordings", isOn: $prefs.hideFromScreenCapture)
        }
        Section {
            Toggle("Open when the pointer reaches the notch", isOn: $prefs.openOnHover)
            Toggle("Haptic feedback when it opens", isOn: $prefs.haptics)
            Toggle("Show downloads from Ardia", isOn: $prefs.showDownloads)
        } header: {
            Text("Notch")
        } footer: {
            Text(prefs.openOnHover
                ? "Without the menu bar icon, open Settings with the gear in the open notch, by right-clicking the notch, or by opening \(AppInfo.name) again."
                : "Click the notch to open it. Open Settings with the gear in the open notch, by right-clicking the notch, or by opening \(AppInfo.name) again.")
        }
    }
}

private struct HUDPane: View {
    @Bindable var prefs: Preferences
    let systemHUD: SystemHUD

    var body: some View {
        Section {
            Toggle("Replace the macOS indicator", isOn: $prefs.replaceSystemHUD)
            if prefs.replaceSystemHUD, !systemHUD.isAccessibilityTrusted {
                HStack {
                    Label("Needs Accessibility access", systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                    Spacer()
                    Button("Allow…") { systemHUD.requestAccess() }
                }
            }
        } footer: {
            Text(status)
        }
        Section("Show in the notch") {
            Toggle("Volume", isOn: $prefs.showVolumeHUD)
            Toggle("Display brightness", isOn: $prefs.showBrightnessHUD)
            Toggle("Percentage beside the bar", isOn: $prefs.hudShowsPercentage)
        }
        Section {
            LabeledContent("Finer steps", value: "⌥⇧ with the volume or brightness keys")
            LabeledContent("Sound or Displays settings", value: "⌥ with the keys")
        }
    }

    private var status: String {
        if systemHUD.isIntercepting {
            return "\(AppInfo.name) is handling the volume and brightness keys."
        }
        if prefs.replaceSystemHUD {
            return "Until \(AppInfo.name) has Accessibility access, macOS shows its own indicator too, and brightness changes don't appear in the notch."
        }
        return "macOS shows its own indicator as well."
    }
}

private struct MediaPane: View {
    @Bindable var prefs: Preferences
    let nowPlaying: NowPlaying

    var body: some View {
        Section("Closed notch") {
            Toggle("Show what's playing", isOn: $prefs.showLiveActivity)
            Picker("After pausing", selection: $prefs.pausedLinger) {
                Text("Hide at once").tag(0)
                Text("Keep for 5 seconds").tag(5)
                Text("Keep for 15 seconds").tag(15)
                Text("Keep for 1 minute").tag(60)
                Text("Keep until the player quits").tag(-1)
            }
            .disabled(!prefs.showLiveActivity)
            Toggle("Color the bars and progress with the artwork", isOn: $prefs.tintFromArtwork)
        }
        Section("Source") {
            LabeledContent("Playing") {
                Text(nowPlaying.info.map { "\($0.title) · \($0.artist)" } ?? "Nothing")
                    .lineLimit(1)
            }
            LabeledContent("Media access") {
                if nowPlaying.isAdapterAvailable {
                    Label("Working", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                } else {
                    Label("Unavailable", systemImage: "xmark.circle.fill").foregroundStyle(.red)
                }
            }
        }
    }
}

private struct DevicesPane: View {
    @Bindable var prefs: Preferences
    let bluetooth: BluetoothMonitor

    var body: some View {
        Section {
            Toggle("Show devices as they connect and disconnect", isOn: $prefs.showBluetoothActivity)
        } footer: {
            Text("Battery levels appear for headphones that report one, such as AirPods and Beats, and for keyboards, mice and trackpads. macOS doesn't share iPhone, iPad or Apple Watch battery levels with apps.")
        }
        Section("Paired") {
            if bluetooth.devices.isEmpty {
                Text("No paired Bluetooth devices")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(bluetooth.devices) { device in
                    LabeledContent {
                        Text(device.isConnected ? (device.battery.map { "\($0)%" } ?? "Connected") : "Not connected")
                            .foregroundStyle(device.isConnected ? .primary : .secondary)
                    } label: {
                        Label(device.name, systemImage: device.symbol)
                    }
                }
            }
        }
        .onAppear { bluetooth.refresh() }
    }
}

private struct BatteryPane: View {
    @Bindable var prefs: Preferences
    let battery: BatteryMonitor

    var body: some View {
        Section("Alerts") {
            Toggle("Show when charging starts", isOn: $prefs.showChargingActivity)
            Toggle("Warn when the battery runs low", isOn: $prefs.showLowBatteryAlert)
            Picker("Warn at", selection: $prefs.lowBatteryThreshold) {
                ForEach([10, 15, 20, 25, 30], id: \.self) { level in
                    Text("\(level)%").tag(level)
                }
            }
            .disabled(!prefs.showLowBatteryAlert)
        }
        if battery.hasBattery {
            Section("Now") {
                LabeledContent("Charge", value: "\(battery.percent)%")
                LabeledContent("Power", value: battery.isPluggedIn
                    ? (battery.isCharging ? "Charging" : "Power adapter")
                    : "Battery")
            }
        }
    }
}

private struct TimersPane: View {
    @Bindable var prefs: Preferences

    var body: some View {
        Section {
            Toggle("Show timers in the notch", isOn: $prefs.showTimers)
            Toggle("Show a running timer on the closed notch", isOn: $prefs.showTimerInClosedNotch)
                .disabled(!prefs.showTimers)
            Toggle("Play a sound when a timer ends or it's time to drink", isOn: $prefs.timerSound)
                .disabled(!prefs.showTimers)
        } footer: {
            Text("A running Pomodoro, timer or stopwatch takes the closed notch's sides in place of now playing; a download still comes first.")
        }
        Section("Pomodoro") {
            Stepper("Focus: \(prefs.pomodoroFocusMinutes) min", value: $prefs.pomodoroFocusMinutes, in: 5...120, step: 5)
            Stepper("Short break: \(prefs.pomodoroShortBreakMinutes) min", value: $prefs.pomodoroShortBreakMinutes, in: 1...30)
            Stepper("Long break: \(prefs.pomodoroLongBreakMinutes) min", value: $prefs.pomodoroLongBreakMinutes, in: 5...60, step: 5)
            Stepper("Long break after \(prefs.pomodoroLongBreakEvery) sessions", value: $prefs.pomodoroLongBreakEvery, in: 2...8)
            Toggle("Start the next session by itself", isOn: $prefs.pomodoroAutoStart)
        }
        .disabled(!prefs.showTimers)
        Section {
            Stepper("Goal: \(prefs.waterGoal) glasses a day", value: $prefs.waterGoal, in: 1...20)
            Picker("Glass", selection: $prefs.waterGlassML) {
                ForEach([150, 200, 250, 300, 330, 400, 500], id: \.self) { Text("\($0) ml").tag($0) }
            }
            Picker("Remind me", selection: $prefs.waterReminderMinutes) {
                Text("Never").tag(0)
                Text("Every 30 minutes").tag(30)
                Text("Every 45 minutes").tag(45)
                Text("Every hour").tag(60)
                Text("Every 90 minutes").tag(90)
                Text("Every 2 hours").tag(120)
            }
        } header: {
            Text("Water")
        } footer: {
            Text("A reminder comes that long after your last glass, until you reach the day's goal. The count starts over at midnight.")
        }
        .disabled(!prefs.showTimers)
    }
}

private struct MirrorPane: View {
    @Bindable var prefs: Preferences

    var body: some View {
        Section {
            Toggle("Show the mirror in the notch", isOn: $prefs.showMirror)
            Toggle("Show as a mirror does", isOn: $prefs.mirrorFlip)
                .disabled(!prefs.showMirror)
            Toggle("Ring light", isOn: $prefs.ringLight)
                .disabled(!prefs.showMirror)
            LabeledContent("Brightness") {
                Slider(value: $prefs.ringLightBrightness, in: 0.05...1)
            }
            .disabled(!prefs.showMirror || !prefs.ringLight)
            LabeledContent("Color") {
                Slider(value: $prefs.ringLightWarmth, in: 0...1) {
                    EmptyView()
                } minimumValueLabel: {
                    Text("Cool")
                } maximumValueLabel: {
                    Text("Warm")
                }
            }
            .disabled(!prefs.showMirror || !prefs.ringLight)
        } header: {
            Text("Mirror")
        } footer: {
            Text("The camera runs only while the mirror shows, and nothing is recorded. The mirror stays open when the pointer leaves the notch; Esc or a click elsewhere puts it away.")
        }
        Section {
            Toggle("Show the teleprompter in the notch", isOn: $prefs.showTeleprompter)
            TextEditor(text: $prefs.teleprompterScript)
                .font(.body)
                .frame(minHeight: 160)
                .scrollContentBackground(.hidden)
            Picker("Speed", selection: $prefs.teleprompterSpeed) {
                ForEach(Teleprompter.speeds, id: \.self) { Text("\($0) points a second").tag($0) }
            }
            Picker("Text size", selection: $prefs.teleprompterFontSize) {
                ForEach(Teleprompter.fontSizes, id: \.self) { Text("\($0) pt").tag($0) }
            }
            Toggle("Mirror the text, for teleprompter glass", isOn: $prefs.teleprompterFlip)
        } header: {
            Text("Teleprompter")
        } footer: {
            Text("The script scrolls up from right under the camera, so your eyes stay near the lens. While it plays the notch stays open; Esc puts it away.")
        }
        .disabled(!prefs.showTeleprompter)
    }
}

private struct ScreenTimePane: View {
    let recorder: ScreenTimeRecorder
    let systemHUD: SystemHUD
    @State private var server = ScreenTimeRecorder.productionServer
    @State private var token = ""

    var body: some View {
        if !recorder.isConnected, recorder.isRecorderInstalled || recorder.isRecorderRunning || recorder.recorderConnection != nil {
            Section {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Replace btd Recorder")
                    Text("\(AppInfo.name) records screen time for btd with the same code, folder and settings. It copies btd Recorder's connection, quits it and moves it to the Trash. Everything recorded so far stays.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                HStack {
                    Spacer()
                    if recorder.isBusy { ProgressView().controlSize(.small) }
                    Button("Replace btd Recorder") { Task { await recorder.takeOverFromRecorder() } }
                        .buttonStyle(.borderedProminent)
                        .disabled(recorder.isBusy || recorder.recorderConnection == nil || !ScreenTimeRecorder.canTakeOver)
                }
            } footer: {
                if !ScreenTimeRecorder.canTakeOver {
                    Text("Development builds can't replace btd Recorder. Use the installed \(ScreenTimeRecorder.installedName).")
                } else if recorder.recorderConnection == nil {
                    Text("btd Recorder isn't connected to btd. Connect with a recorder token below.")
                } else {
                    Text("macOS asks once whether \(AppInfo.name) may use btd Recorder's token from your keychain. Choose Always Allow.")
                }
            }
        }

        if recorder.isConnected {
            Section("btd") {
                LabeledContent("Account", value: recorder.accountName ?? "Connected")
                LabeledContent("Server", value: recorder.session?.server.host() ?? "")
                LabeledContent("Status", value: status)
                if let screen = recorder.screen {
                    LabeledContent("Recorded today", value: Self.duration(screen.todaySeconds))
                    LabeledContent("Last upload") {
                        if let last = screen.lastUpload {
                            Text("\(last, style: .relative) ago")
                        } else {
                            Text("Not yet")
                        }
                    }
                }
                HStack {
                    Spacer()
                    Button("Disconnect", role: .destructive) { recorder.disconnect() }
                }
            }
            if recorder.isRecorderRunning {
                Section {
                    HStack {
                        Label("btd Recorder is running, so \(AppInfo.name) isn't recording.", systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                        Spacer()
                        Button("Quit btd Recorder") { Task { await recorder.quitRecorder() } }
                    }
                }
            }
            Section {
                PermissionRow(
                    title: "Accessibility",
                    detail: "Window titles, documents and the focused control. Also used for the volume and brightness keys.",
                    isGranted: systemHUD.isAccessibilityTrusted,
                    grant: { systemHUD.requestAccess() },
                    openSettings: { systemHUD.openAccessibilitySettings() }
                )
                if let note = recorder.screen?.permissionNote {
                    Text(note).foregroundStyle(.secondary)
                }
            } header: {
                Text("Permissions")
            } footer: {
                Text("What \(AppInfo.name) records is chosen in btd › Settings › Projects & time › Mac recorder. For websites, macOS asks once per browser to let \(AppInfo.name) read the front tab. \(AppInfo.name) takes no screenshots, so it doesn't need Screen Recording.")
            }
        } else {
            Section {
                TextField("Server", text: $server)
                SecureField("Recorder token", text: $token)
                HStack {
                    Spacer()
                    if recorder.isBusy { ProgressView().controlSize(.small) }
                    Button("Connect") {
                        Task {
                            await recorder.connect(server: server, token: token)
                            if recorder.isConnected { token = "" }
                        }
                    }
                    .disabled(recorder.isBusy || token.isEmpty)
                }
            } header: {
                Text("Connect to btd")
            } footer: {
                Text("Make a recorder token in btd › Settings › Projects & time › Mac recorder. It can only upload screen time and read what to record.")
            }
        }

        if let error = recorder.error {
            Section {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
            }
        }
    }

    private var status: String {
        guard let screen = recorder.screen else {
            return recorder.isRecorderRunning ? "Waiting for btd Recorder to quit" : "Not recording"
        }
        if !screen.enabled { return "Paused in btd" }
        if let error = screen.error { return error }
        return "Recording"
    }

    private static func duration(_ seconds: Double) -> String {
        let formatter = DateComponentsFormatter()
        formatter.allowedUnits = seconds >= 3600 ? [.hour, .minute] : [.minute]
        formatter.unitsStyle = .abbreviated
        return formatter.string(from: seconds) ?? "0m"
    }
}

private struct AboutPane: View {
    var body: some View {
        Section {
            HStack(spacing: 14) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: 56, height: 56)
                VStack(alignment: .leading, spacing: 2) {
                    Text(AppInfo.name).font(.title2.weight(.semibold))
                    Text("Version \(AppInfo.version)").foregroundStyle(.secondary)
                }
            }
            .padding(.vertical, 4)
        }
        Section("Credits") {
            Text("Now-playing info comes from mediaremote-adapter by Jonas van den Berg and contributors, used under the BSD 3-Clause License.")
            Link("github.com/ungive/mediaremote-adapter", destination: URL(string: "https://github.com/ungive/mediaremote-adapter")!)
        }
    }
}
