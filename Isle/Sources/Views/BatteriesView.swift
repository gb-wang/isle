import SwiftUI

/// Battery levels of the Mac and every connected device, as rings, like the
/// Batteries widget. Earbuds show each bud and the case.
struct BatteriesView: View {
    let model: NotchModel

    struct Entry: Identifiable {
        var id: String
        var name: String
        var detail: String?
        var symbol: String
        var percent: Int?
        var isCharging = false
        var isLowPowerMode = false
    }

    var body: some View {
        let entries = entries
        ViewThatFits(in: .horizontal) {
            row(entries)
            ScrollView(.horizontal, showsIndicators: false) { row(entries) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task {
            while !Task.isCancelled {
                model.bluetooth.refresh()
                try? await Task.sleep(for: .seconds(5))
            }
        }
    }

    private func row(_ entries: [Entry]) -> some View {
        HStack(alignment: .top, spacing: 10) {
            ForEach(entries) { BatteryRing(entry: $0) }
        }
        .fixedSize()
        .frame(maxWidth: .infinity)
    }

    private var entries: [Entry] {
        var entries: [Entry] = []
        let battery = model.battery
        if battery.hasBattery {
            entries.append(Entry(
                id: "mac", name: "This Mac", symbol: "laptopcomputer", percent: battery.percent,
                isCharging: battery.isCharging, isLowPowerMode: battery.isLowPowerMode
            ))
        }
        for device in model.bluetooth.connected {
            if device.batteries.count <= 1 {
                entries.append(Entry(id: device.id, name: device.name, symbol: device.symbol, percent: device.battery))
                continue
            }
            for part in device.batteries {
                entries.append(Entry(
                    id: "\(device.id)-\(part.id)", name: device.name, detail: part.label,
                    symbol: Self.symbol(for: part, device: device), percent: part.percent
                ))
            }
        }
        return entries
    }

    private static func symbol(for part: BatteryPart, device: BluetoothDevice) -> String {
        let isPro = device.name.lowercased().contains("pro")
        switch part.label {
        case "Left": return isPro ? SymbolName.first("airpodpro.left", "airpod.left", device.symbol) : SymbolName.first("airpod.left", device.symbol)
        case "Right": return isPro ? SymbolName.first("airpodpro.right", "airpod.right", device.symbol) : SymbolName.first("airpod.right", device.symbol)
        case "Case":
            return isPro
                ? SymbolName.first("airpodspro.chargingcase.wireless.fill", "airpods.chargingcase.fill", "case.fill")
                : SymbolName.first("airpods.chargingcase.fill", "case.fill")
        default: return device.symbol
        }
    }
}

struct BatteryRing: View {
    var entry: BatteriesView.Entry

    var body: some View {
        VStack(spacing: 5) {
            ZStack {
                if let percent = entry.percent {
                    ProgressRing(progress: Double(percent) / 100, tint: tint(percent), lineWidth: 4)
                } else {
                    Circle()
                        .strokeBorder(.white.opacity(0.14), style: StrokeStyle(lineWidth: 2, dash: [3, 3]))
                }
                Image(systemName: entry.symbol)
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(.white.opacity(entry.percent == nil ? 0.4 : 1))
            }
            .frame(width: 48, height: 48)
            .overlay(alignment: .topTrailing) {
                if entry.isCharging {
                    Image(systemName: "bolt.fill")
                        .font(.system(size: 8, weight: .heavy))
                        .foregroundStyle(.black)
                        .frame(width: 15, height: 15)
                        .background(Circle().fill(.green))
                        .offset(x: 3, y: -2)
                }
            }

            VStack(spacing: 1) {
                Text(entry.percent.map { "\($0)%" } ?? "—")
                    .font(.system(size: 12, weight: .semibold, design: .rounded).monospacedDigit())
                    .foregroundStyle(.white.opacity(entry.percent == nil ? 0.45 : 1))
                    .contentTransition(.numericText(value: Double(entry.percent ?? 0)))
                Text(entry.detail ?? entry.name)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.white.opacity(0.5))
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
        }
        .frame(width: 76)
        .help(help)
    }

    private var help: String {
        let name = [entry.name, entry.detail].compactMap { $0 }.joined(separator: " · ")
        guard let percent = entry.percent else { return "\(entry.name) doesn't share its battery level with the Mac" }
        return "\(name): \(percent)%\(entry.isCharging ? ", charging" : "")"
    }

    private func tint(_ percent: Int) -> Color {
        if entry.isCharging { return .green }
        if entry.isLowPowerMode { return .yellow }
        if percent <= 20 { return .red }
        return .white
    }
}
