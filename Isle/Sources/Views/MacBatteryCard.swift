import SwiftUI

/// The Mac's own battery beside the Bluetooth devices: charge, time left, wear, and
/// Low Power Mode.
struct MacBatteryCard: View {
    let battery: BatteryMonitor

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 11) {
                ZStack {
                    ProgressRing(progress: Double(battery.percent) / 100, tint: tint, lineWidth: 4)
                    Image(systemName: "laptopcomputer")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(.white)
                }
                .frame(width: 46, height: 46)
                .overlay(alignment: .topTrailing) {
                    if battery.isCharging {
                        Image(systemName: "bolt.fill")
                            .font(.system(size: 8, weight: .heavy))
                            .foregroundStyle(.black)
                            .frame(width: 15, height: 15)
                            .background(Circle().fill(.green))
                            .offset(x: 3, y: -2)
                    }
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(battery.percent)%")
                        .font(.system(size: 20, weight: .semibold, design: .rounded).monospacedDigit())
                        .foregroundStyle(.white)
                        .contentTransition(.numericText(value: Double(battery.percent)))
                    Text(status)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(.white.opacity(0.55))
                        .lineLimit(1)
                }
            }

            HStack(spacing: 6) {
                Fact(symbol: "heart.fill", value: battery.health.maximumCapacity.map { "\($0)%" } ?? "—",
                     tint: battery.health.needsService ? .orange : nil)
                    .help(healthHelp)
                Fact(symbol: "arrow.triangle.2.circlepath", value: battery.health.cycleCount.map { "\($0)" } ?? "—")
                    .help(cyclesHelp)
                if let watts = battery.health.watts, watts != 0 {
                    Fact(symbol: watts > 0 ? "bolt.horizontal.fill" : "bolt.fill",
                         value: "\(Int(abs(watts).rounded())) W")
                        .help(watts > 0 ? "The Mac is drawing \(Self.format(abs(watts))) W from its battery"
                                        : "Charging the battery at \(Self.format(abs(watts))) W")
                }
            }

            LowPowerToggle(battery: battery)
        }
        .frame(width: 196, alignment: .leading)
    }

    private var tint: Color {
        if battery.isCharging { return .green }
        if battery.isLowPowerMode { return .yellow }
        if battery.percent <= 20 { return .red }
        return .white
    }

    private var status: String {
        if battery.isCharging {
            if let minutes = battery.minutesToFull { return "Charging · \(Self.duration(minutes)) to full" }
            return "Charging"
        }
        if battery.isPluggedIn { return battery.percent >= 95 ? "Charged" : "Plugged in, not charging" }
        if let minutes = battery.minutesToEmpty { return "\(Self.duration(minutes)) left" }
        return "On battery"
    }

    private var healthHelp: String {
        guard let capacity = battery.health.maximumCapacity else { return "Battery health isn't available" }
        let condition = battery.health.needsService ? "Service recommended" : "Normal"
        return "Maximum capacity \(capacity)% of new · \(condition)"
    }

    private var cyclesHelp: String {
        guard let cycles = battery.health.cycleCount else { return "Cycle count isn't available" }
        if let design = battery.health.designCycleCount { return "\(cycles) of \(design) rated charge cycles" }
        return "\(cycles) charge cycles"
    }

    static func duration(_ minutes: Int) -> String {
        minutes < 60 ? "\(minutes) min" : "\(minutes / 60):\(String(format: "%02d", minutes % 60))"
    }

    private static func format(_ watts: Double) -> String {
        watts < 10 ? String(format: "%.1f", watts) : "\(Int(watts.rounded()))"
    }
}

private struct Fact: View {
    var symbol: String
    var value: String
    var tint: Color?

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: symbol)
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(tint ?? .white.opacity(0.5))
            Text(value)
                .font(.system(size: 11, weight: .semibold).monospacedDigit())
                .foregroundStyle(.white.opacity(0.85))
                .contentTransition(.numericText())
        }
        .padding(.horizontal, 7)
        .frame(height: 22)
        .background(Capsule().fill(.white.opacity(0.08)))
    }
}

private struct LowPowerToggle: View {
    let battery: BatteryMonitor
    @State private var isHovering = false

    var body: some View {
        let on = battery.isLowPowerMode
        Button {
            battery.setLowPowerMode(!on)
        } label: {
            HStack(spacing: 7) {
                Image(systemName: "leaf.fill")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(on ? .black : .yellow)
                    .frame(width: 20, height: 20)
                    .background(Circle().fill(on ? Color.yellow : .white.opacity(0.1)))
                Text("Low Power Mode")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.9))
                Spacer(minLength: 0)
                if battery.isChangingLowPowerMode {
                    ProgressView().controlSize(.mini)
                } else {
                    Text(on ? "On" : "Off")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(on ? .yellow : .white.opacity(0.45))
                }
            }
            .padding(.leading, 4)
            .padding(.trailing, 10)
            .frame(height: 30)
            .background(Capsule().fill(.white.opacity(isHovering ? 0.13 : 0.08)))
            .contentShape(Capsule())
        }
        .buttonStyle(PressScaleStyle())
        .disabled(battery.isChangingLowPowerMode)
        .onHover { isHovering = $0 }
        .help(on ? "Turn off Low Power Mode" : "Turn on Low Power Mode (macOS asks for your password)")
        .animation(Motion.standard, value: on)
    }
}
