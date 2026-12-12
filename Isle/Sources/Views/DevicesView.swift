import AppKit
import SwiftUI

/// The Mac's battery, then every paired Bluetooth device: connected ones first with
/// battery levels, then the rest. Clicking a device that isn't connected connects it,
/// where the Mac can (headphones, speakers, classic keyboards and mice).
struct DevicesView: View {
    let model: NotchModel

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 8), count: 2)

    var body: some View {
        let bluetooth = model.bluetooth
        let battery = model.battery
        let output = model.volume.deviceName
        HStack(alignment: .top, spacing: 18) {
            if battery.hasBattery {
                MacBatteryCard(battery: battery)
                Rectangle().fill(.white.opacity(0.08)).frame(width: 1)
            }
            Group {
                if bluetooth.devices.isEmpty {
                    Text("No paired Bluetooth devices")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.white.opacity(0.45))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView(.vertical, showsIndicators: false) {
                        LazyVGrid(columns: columns, spacing: 8) {
                            ForEach(bluetooth.devices) { device in
                                DeviceTile(
                                    device: device,
                                    isConnecting: bluetooth.connecting.contains(device.id),
                                    isSoundOutput: device.isConnected && device.name == output,
                                    connect: { bluetooth.connect(device) },
                                    disconnect: { bluetooth.disconnect(device) }
                                )
                            }
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity)
        }
        // Phones, watches and LE mice don't announce themselves, and the battery's wear
        // and power draw change quietly, so look again while this shows.
        .task {
            while !Task.isCancelled {
                bluetooth.refresh()
                battery.refresh()
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }
}

struct DeviceTile: View {
    var device: BluetoothDevice
    var isConnecting: Bool
    var isSoundOutput: Bool
    var connect: () -> Void
    var disconnect: () -> Void

    @State private var isHovering = false

    private var canClick: Bool { device.canConnect && !device.isConnected && !isConnecting }

    var body: some View {
        Button {
            if canClick { connect() }
        } label: {
            HStack(spacing: 9) {
                ZStack {
                    Circle().fill(.white.opacity(device.isConnected ? 0.16 : 0.06))
                    Image(systemName: device.symbol)
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(.white.opacity(device.isConnected ? 1 : 0.45))
                }
                .frame(width: 32, height: 32)
                .overlay(alignment: .bottomTrailing) {
                    if isSoundOutput {
                        Image(systemName: "speaker.wave.2.fill")
                            .font(.system(size: 7, weight: .bold))
                            .foregroundStyle(.black)
                            .frame(width: 14, height: 14)
                            .background(Circle().fill(.white))
                            .offset(x: 3, y: 3)
                    }
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(device.name)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white.opacity(device.isConnected ? 1 : 0.6))
                        .lineLimit(1)
                    status
                        .font(.system(size: 10.5, weight: .medium))
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .frame(height: 48)
            .background(
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .fill(.white.opacity(isHovering && canClick ? 0.12 : 0.07))
            )
            .contentShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
        }
        .buttonStyle(PressScaleStyle())
        .onHover { isHovering = $0 }
        .help(help)
        .contextMenu {
            if device.canConnect {
                if device.isConnected {
                    Button("Disconnect", action: disconnect)
                } else {
                    Button("Connect", action: connect)
                }
                Divider()
            }
            Button("Bluetooth Settings…") {
                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.BluetoothSettings")!)
            }
        }
        .animation(Motion.standard, value: device)
    }

    @ViewBuilder
    private var status: some View {
        if isConnecting {
            Text("Connecting…").foregroundStyle(.white.opacity(0.6))
        } else if device.isConnected, device.batteries.count > 1 {
            // Earbuds: each bud and the case.
            HStack(spacing: 6) {
                ForEach(device.batteries) { part in
                    HStack(spacing: 2) {
                        Text(part.label.map { String($0.prefix(1)) } ?? "")
                            .foregroundStyle(.white.opacity(0.45))
                        Text("\(part.percent)%").monospacedDigit()
                            .foregroundStyle(part.percent <= 20 ? .red : .white.opacity(0.75))
                    }
                }
            }
        } else if device.isConnected, let battery = device.battery {
            HStack(spacing: 4) {
                MiniBattery(percent: battery)
                Text("\(battery)%").monospacedDigit()
            }
            .foregroundStyle(.white.opacity(0.7))
        } else if device.isConnected {
            Text("Connected").foregroundStyle(.white.opacity(0.6))
        } else {
            Text(isHovering && canClick ? "Connect" : "Not connected")
                .foregroundStyle(.white.opacity(isHovering && canClick ? 0.8 : 0.4))
        }
    }

    private var help: String {
        if device.isConnected { return device.canConnect ? "Right-click to disconnect" : device.name }
        return device.canConnect ? "Click to connect" : "\(device.name) connects on its own when it's nearby"
    }
}

/// A battery icon small enough for a line of text.
struct MiniBattery: View {
    var percent: Int

    var body: some View {
        let fraction = CGFloat(min(max(percent, 0), 100)) / 100
        ZStack(alignment: .leading) {
            RoundedRectangle(cornerRadius: 2, style: .continuous)
                .strokeBorder(.white.opacity(0.45), lineWidth: 0.8)
            RoundedRectangle(cornerRadius: 1, style: .continuous)
                .fill(percent <= 20 ? Color.red : .white.opacity(0.85))
                .frame(width: max(1.5, 11 * fraction), height: 4)
                .padding(.leading, 1.5)
        }
        .frame(width: 15, height: 7.5)
    }
}
