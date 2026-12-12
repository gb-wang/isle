import SwiftUI

/// Now playing on the closed notch: artwork on the left, a level meter on the right.
struct LiveActivityView: View {
    let model: NotchModel

    var body: some View {
        let nowPlaying = model.nowPlaying
        let fit = WingFit(wing: model.liveWing, height: model.geometry.notchSize.height)
        WingsLayout(notchWidth: model.geometry.notchSize.width, inset: fit.inset) {
            ArtworkView(image: nowPlaying.artwork, size: fit.content, cornerRadius: fit.content / 4)
        } trailing: {
            AudioBars(
                isPlaying: nowPlaying.info?.isPlaying ?? false,
                color: model.prefs.tintFromArtwork ? nowPlaying.artworkColor : .white,
                width: min(AudioBarsView.size.width, fit.content)
            )
        }
    }
}

struct PeekView: View {
    let activity: Activity
    let model: NotchModel

    var body: some View {
        switch activity {
        case .hud(let kind):
            HUDPeek(kind: kind, model: model)
        case .bluetooth(let device):
            BluetoothPeek(device: device, notchWidth: model.geometry.notchSize.width)
        case .power(let kind):
            PowerPeek(kind: kind, battery: model.battery, notchWidth: model.geometry.notchSize.width)
        case .download(let download):
            DownloadPeek(download: download, notchWidth: model.geometry.notchSize.width)
        case .timer(let alert):
            TimerPeek(alert: alert, notchWidth: model.geometry.notchSize.width)
        }
    }
}

/// Volume or brightness: the symbol on the left, the level on the right.
struct HUDPeek: View {
    let kind: HUDKind
    let model: NotchModel

    var body: some View {
        let value = level
        WingsLayout(notchWidth: model.geometry.notchSize.width) {
            symbol(for: value)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 26, alignment: .leading)
        } trailing: {
            HStack(spacing: 7) {
                if model.prefs.hudShowsPercentage {
                    Text("\(Int((value * 100).rounded()))")
                        .font(.system(size: 11, weight: .semibold, design: .rounded).monospacedDigit())
                        .foregroundStyle(.white.opacity(0.85))
                        .contentTransition(.numericText(value: value))
                        .frame(width: 26, alignment: .trailing)
                }
                LevelBar(value: value, tint: isMuted ? Color(white: 0.45) : .white)
                    .frame(width: 44, height: 5)
            }
        }
        .animation(Motion.level, value: value)
    }

    private var isMuted: Bool { kind == .volume && model.volume.isMuted }

    private var level: Double {
        switch kind {
        case .volume: isMuted ? 0 : Double(model.volume.volume)
        case .brightness: Double(model.brightness.brightness)
        }
    }

    private func symbol(for value: Double) -> Image {
        switch kind {
        case .volume:
            if isMuted { return Image(systemName: "speaker.slash.fill") }
            if value <= 0 { return Image(systemName: "speaker.fill") }
            return Image(systemName: "speaker.wave.3.fill", variableValue: value)
        case .brightness:
            return Image(systemName: value < 0.5 ? "sun.min.fill" : "sun.max.fill")
        }
    }
}

struct BluetoothPeek: View {
    let device: BluetoothActivity
    let notchWidth: CGFloat

    var body: some View {
        WingsLayout(notchWidth: notchWidth) {
            HStack(spacing: 7) {
                Image(systemName: device.symbol)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(.white)
                Text(device.name)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.white)
                    .lineLimit(1)
            }
        } trailing: {
            if device.connected, let battery = device.battery {
                BatteryReadout(percent: battery, isCharging: false)
                    .transition(.opacity)
            } else {
                Text(device.connected ? "Connected" : "Disconnected")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(device.connected ? Color.green : .white.opacity(0.5))
            }
        }
        .animation(Motion.standard, value: device.battery)
    }
}

struct PowerPeek: View {
    let kind: PowerActivity
    let battery: BatteryMonitor
    let notchWidth: CGFloat

    var body: some View {
        WingsLayout(notchWidth: notchWidth) {
            switch kind {
            case .charging:
                HStack(spacing: 5) {
                    Image(systemName: "bolt.fill").foregroundStyle(.green)
                    Text("Charging").foregroundStyle(.white)
                }
                .font(.system(size: 12, weight: .semibold))
            case .lowBattery:
                Text("Low Battery")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.red)
            }
        } trailing: {
            BatteryReadout(percent: battery.percent, isCharging: kind == .charging, isLowPowerMode: battery.isLowPowerMode)
        }
    }
}
