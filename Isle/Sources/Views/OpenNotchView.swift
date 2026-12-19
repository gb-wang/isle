import SwiftUI

/// The open notch: tabs and status beside the physical notch, a panel below.
struct OpenNotchView: View {
    let model: NotchModel

    var body: some View {
        let tab = model.visibleTab
        VStack(spacing: 0) {
            header(tab)
                .frame(height: model.geometry.notchSize.height)
            // Each tab carries its own margins, so a tab coming in is laid out once at
            // its final place and only fades; margins shared and animated between tabs
            // made the full calendar lay itself out again on every frame.
            Group {
                switch tab {
                case .media:
                    MediaPlayerView(model: model).modifier(TabMargins())
                case .devices:
                    DevicesView(model: model).modifier(TabMargins())
                case .downloads:
                    DownloadsView(downloads: model.downloads).modifier(TabMargins())
                case .timers:
                    TimersView(timers: model.timers).modifier(TabMargins())
                case .mirror:
                    MirrorView(model: model).modifier(TabMargins(horizontal: 16, top: 4, bottom: 16))
                case .teleprompter:
                    TeleprompterView(model: model).modifier(TabMargins(horizontal: 26, top: 2, bottom: 12))
                case .calendar:
                    CalendarPanelView(model: model).modifier(TabMargins())
                case .fullCalendar:
                    FullCalendarView(model: model).modifier(TabMargins(horizontal: 34, top: 14, bottom: 26))
                case .launcher:
                    LauncherView(launcher: model.launcher).modifier(TabMargins(horizontal: 18, top: 6, bottom: 12))
                }
            }
            .transition(.opacity)
        }
        .animation(Motion.standard, value: tab)
    }

    private func header(_ tab: NotchTab) -> some View {
        HStack(spacing: 0) {
            HStack(spacing: 2) {
                HeaderButton(symbol: "music.note", isSelected: tab == .media, help: "Now Playing") { model.tab = .media }
                if model.prefs.showLauncher {
                    HeaderButton(symbol: "magnifyingglass", isSelected: tab == .launcher, help: launcherHelp) {
                        if tab == .launcher { model.tab = .media } else { model.showLauncher() }
                    }
                    .accessibilityIdentifier("tab.launcher")
                }
                if model.prefs.showCalendar {
                    HeaderButton(
                        symbol: tab == .fullCalendar ? "calendar.day.timeline.left" : "calendar",
                        isSelected: tab == .calendar || tab == .fullCalendar,
                        help: tab == .calendar ? "Full calendar" : tab == .fullCalendar ? "Day list" : "Calendar"
                    ) { model.toggleCalendar() }
                    .accessibilityIdentifier("tab.calendar")
                }
                if model.prefs.showTimers {
                    HeaderButton(isSelected: tab == .timers, help: "Timers") { model.tab = .timers } label: {
                        TimersGlyph(timers: model.timers)
                    }
                    .accessibilityIdentifier("tab.timers")
                }
                if !model.downloads.items.isEmpty {
                    HeaderButton(isSelected: tab == .downloads, help: "Downloads") { model.tab = .downloads } label: {
                        DownloadsGlyph(progress: model.downloads.progress, isActive: !model.downloads.active.isEmpty)
                    }
                    .transition(.opacity.combined(with: .scale(scale: 0.92)))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .animation(Motion.standard, value: model.downloads.items.isEmpty)

            Color.clear.frame(width: model.geometry.notchSize.width)

            HStack(spacing: 2) {
                if model.prefs.showMirror {
                    HeaderButton(symbol: "web.camera", isSelected: tab == .mirror, help: "Mirror") {
                        model.tab = tab == .mirror ? .media : .mirror
                    }
                    .accessibilityIdentifier("tab.mirror")
                }
                if model.prefs.showTeleprompter {
                    HeaderButton(symbol: "text.alignleft", isSelected: tab == .teleprompter, help: "Teleprompter") {
                        model.tab = tab == .teleprompter ? .media : .teleprompter
                    }
                    .accessibilityIdentifier("tab.teleprompter")
                }
                HeaderButton(isSelected: tab == .devices, help: "Battery & Bluetooth") {
                    model.tab = tab == .devices ? .media : .devices
                } label: {
                    if model.battery.hasBattery {
                        BatteryReadout(
                            percent: model.battery.percent,
                            isCharging: model.battery.isCharging,
                            isLowPowerMode: model.battery.isLowPowerMode
                        )
                    } else {
                        BluetoothIcon(height: 13)
                    }
                }
                HeaderButton(symbol: "gearshape.fill", help: "Settings") { model.openSettings() }
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(.horizontal, 12)
    }
}

extension OpenNotchView {
    fileprivate var launcherHelp: String {
        let shortcut = LauncherShortcut(rawValue: model.prefs.launcherShortcut)?.combo
        return shortcut.map { "Search (\($0.title))" } ?? "Search"
    }
}

/// The Timers tab's icon: tinted with the running timer's color.
struct TimersGlyph: View {
    let timers: FocusTimers

    var body: some View {
        if let running = timers.runningMode {
            HeaderSymbol(name: "timer").foregroundStyle(timers.tint(for: running))
        } else {
            HeaderSymbol(name: "timer")
        }
    }
}

/// The Downloads tab's icon: an arrow, ringed with progress while downloading.
struct DownloadsGlyph: View {
    var progress: Double?
    var isActive: Bool

    var body: some View {
        if isActive {
            ZStack {
                ProgressRing(progress: progress ?? 0, tint: .downloadTint, lineWidth: 1.8)
                Image(systemName: "arrow.down")
                    .font(.system(size: 7.5, weight: .heavy))
            }
            .frame(width: 15, height: 15)
        } else {
            HeaderSymbol(name: "arrow.down.circle")
        }
    }
}

private struct TabMargins: ViewModifier {
    var horizontal: CGFloat = 22
    var top: CGFloat = 8
    var bottom: CGFloat = 18

    func body(content: Content) -> some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(EdgeInsets(top: top, leading: horizontal, bottom: bottom, trailing: horizontal))
    }
}
