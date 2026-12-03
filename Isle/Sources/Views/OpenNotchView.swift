import SwiftUI

/// The open notch: tabs and status beside the physical notch, a panel below.
struct OpenNotchView: View {
    let model: NotchModel

    var body: some View {
        let tab = model.visibleTab
        VStack(spacing: 0) {
            header(tab)
                .frame(height: model.geometry.notchSize.height)
            Group {
                switch tab {
                case .media:
                    MediaPlayerView(model: model)
                case .devices:
                    DevicesView(model: model)
                case .batteries:
                    BatteriesView(model: model)
                case .downloads:
                    DownloadsView(downloads: model.downloads)
                }
            }
            .transition(.opacity)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.horizontal, 22)
            .padding(.top, 8)
            .padding(.bottom, 18)
        }
        .animation(.smooth(duration: 0.2), value: tab)
    }

    private func header(_ tab: NotchTab) -> some View {
        HStack(spacing: 0) {
            HStack(spacing: 2) {
                HeaderButton(symbol: "music.note", isSelected: tab == .media, help: "Now Playing") { model.tab = .media }
                HeaderButton(isSelected: tab == .devices, help: "Bluetooth") { model.tab = .devices } label: {
                    BluetoothIcon(height: 13)
                }
                if !model.downloads.items.isEmpty {
                    HeaderButton(isSelected: tab == .downloads, help: "Downloads") { model.tab = .downloads } label: {
                        DownloadsGlyph(progress: model.downloads.progress, isActive: !model.downloads.active.isEmpty)
                    }
                    .transition(.opacity.combined(with: .scale(scale: 0.8)))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .animation(.smooth(duration: 0.25), value: model.downloads.items.isEmpty)

            Color.clear.frame(width: model.geometry.notchSize.width)

            HStack(spacing: 4) {
                HeaderButton(isSelected: tab == .batteries, help: "Batteries") {
                    model.tab = tab == .batteries ? .media : .batteries
                } label: {
                    if model.battery.hasBattery {
                        BatteryReadout(
                            percent: model.battery.percent,
                            isCharging: model.battery.isCharging,
                            isLowPowerMode: model.battery.isLowPowerMode
                        )
                    } else {
                        HeaderSymbol(name: "battery.100percent")
                    }
                }
                HeaderButton(symbol: "gearshape.fill", help: "Settings") { model.openSettings() }
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(.horizontal, 12)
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
