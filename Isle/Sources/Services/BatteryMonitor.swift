import Foundation
import IOKit
import IOKit.ps
import Observation
import os

private let log = Logger(subsystem: "com.gbwang.isle", category: "battery")

/// The internal battery's charge and power source, with an event when the
/// charger is plugged in or the charge drops to the warning level.
@Observable
final class BatteryMonitor {
    private(set) var percent = 100
    private(set) var isCharging = false
    private(set) var isPluggedIn = false
    private(set) var hasBattery = false
    private(set) var isLowPowerMode = ProcessInfo.processInfo.isLowPowerModeEnabled
    /// While macOS asks for an administrator's password to change Low Power Mode.
    private(set) var isChangingLowPowerMode = false

    /// Minutes, while macOS has an estimate (it doesn't for a moment after plugging in).
    private(set) var minutesToEmpty: Int?
    private(set) var minutesToFull: Int?
    private(set) var health = BatteryHealth()

    @ObservationIgnored var onEvent: ((PowerActivity) -> Void)?

    fileprivate static weak var active: BatteryMonitor?

    @ObservationIgnored private let prefs: Preferences
    @ObservationIgnored private var source: CFRunLoopSource?
    @ObservationIgnored private var lowPowerObserver: NSObjectProtocol?

    init(prefs: Preferences) {
        self.prefs = prefs
    }

    func start() {
        guard source == nil else { return }
        Self.active = self
        if let source = IOPSNotificationCreateRunLoopSource(powerSourcesChanged, nil)?.takeRetainedValue() {
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
            self.source = source
        }
        lowPowerObserver = NotificationCenter.default.addObserver(
            forName: .NSProcessInfoPowerStateDidChange, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.isLowPowerMode = ProcessInfo.processInfo.isLowPowerModeEnabled
            }
        }
        update(notify: false)
    }

    fileprivate func update(notify: Bool) {
        guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef] else { return }

        for source in sources {
            guard let description = IOPSGetPowerSourceDescription(blob, source)?.takeUnretainedValue() as? [String: Any],
                  description[kIOPSTypeKey] as? String == kIOPSInternalBatteryType else { continue }

            let current = description[kIOPSCurrentCapacityKey] as? Int ?? 0
            let capacity = description[kIOPSMaxCapacityKey] as? Int ?? 100
            let newPercent = capacity > 0 ? Int((Double(current) / Double(capacity) * 100).rounded()) : current
            let pluggedIn = description[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue
            let charging = description[kIOPSIsChargingKey] as? Bool ?? false
            minutesToEmpty = Self.minutes(description[kIOPSTimeToEmptyKey])
            minutesToFull = Self.minutes(description[kIOPSTimeToFullChargeKey])
            health = BatteryHealth.read() ?? health

            let wasPluggedIn = isPluggedIn
            let oldPercent = percent
            hasBattery = true
            percent = newPercent
            isPluggedIn = pluggedIn
            isCharging = charging

            guard notify else { return }
            if pluggedIn, !wasPluggedIn {
                log.info("Charger connected at \(newPercent)%")
                onEvent?(.charging)
            } else if !pluggedIn {
                let threshold = prefs.lowBatteryThreshold
                if newPercent <= threshold, oldPercent > threshold {
                    log.info("Battery low: \(newPercent)%")
                    onEvent?(.lowBattery)
                }
            }
            return
        }
        hasBattery = false
    }

    /// Cycle count, capacity and power draw change slowly and announce nothing, so the
    /// battery panel asks again while it shows. It still announces a charger plugged in
    /// since the last look: otherwise a poll landing first would swallow it.
    func refresh() {
        update(notify: true)
    }

    /// Low Power Mode belongs to powerd, which takes it only from root: `pmset`, with
    /// macOS's administrator prompt (Touch ID where the Mac has it).
    func setLowPowerMode(_ on: Bool) {
        guard !isChangingLowPowerMode else { return }
        isChangingLowPowerMode = true
        Task {
            let ok = await Task.detached { Self.runPmset(on) }.value
            isChangingLowPowerMode = false
            isLowPowerMode = ProcessInfo.processInfo.isLowPowerModeEnabled
            log.info("Low Power Mode \(on ? "on" : "off", privacy: .public): \(ok ? "done" : "not changed", privacy: .public)")
        }
    }

    private nonisolated static func runPmset(_ on: Bool) -> Bool {
        // Macs with High Power Mode call it powermode (0 automatic, 1 low, 2 high);
        // others lowpowermode.
        let key = pmsetKey()
        let script = "do shell script \"/usr/bin/pmset -a \(key) \(on ? 1 : 0)\" with administrator privileges"
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-e", script]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
            process.waitUntilExit()
            return process.terminationStatus == 0
        } catch {
            return false
        }
    }

    private nonisolated static func pmsetKey() -> String {
        let process = Process()
        let pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
        process.arguments = ["-g"]
        process.standardOutput = pipe
        guard (try? process.run()) != nil else { return "lowpowermode" }
        let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        let hasPowerMode = output.split(separator: "\n").contains {
            $0.split(separator: " ", omittingEmptySubsequences: true).first == "powermode"
        }
        return hasPowerMode ? "powermode" : "lowpowermode"
    }

    private static func minutes(_ value: Any?) -> Int? {
        guard let minutes = value as? Int, minutes > 0, minutes < 60 * 48 else { return nil }
        return minutes
    }
}

/// What the smart battery says about its own wear, as System Settings › Battery shows it.
struct BatteryHealth: Equatable {
    var cycleCount: Int?
    /// The cycles the battery is rated for (1000 on Apple silicon MacBooks).
    var designCycleCount: Int?
    /// Full charge as a share of the new battery's, capped at 100 like macOS shows it.
    var maximumCapacity: Int?
    /// Watts flowing out of the battery (positive) or into it (negative).
    var watts: Double?
    var temperature: Double?

    var needsService: Bool { (maximumCapacity ?? 100) < 80 }

    static func read() -> BatteryHealth? {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        var unmanaged: Unmanaged<CFMutableDictionary>?
        guard IORegistryEntryCreateCFProperties(service, &unmanaged, kCFAllocatorDefault, 0) == KERN_SUCCESS,
              let props = unmanaged?.takeRetainedValue() as? [String: Any] else { return nil }
        // Newer Macs keep the capacities in BatteryData; older ones at the top level.
        let data = props["BatteryData"] as? [String: Any] ?? [:]
        func int(_ key: String) -> Int? { props[key] as? Int ?? data[key] as? Int }

        var health = BatteryHealth()
        health.cycleCount = int("CycleCount")
        health.designCycleCount = int("DesignCycleCount9C") ?? int("DesignCycleCount")
        if let design = int("DesignCapacity"), design > 0,
           let full = int("NominalChargeCapacity") ?? int("AppleRawMaxCapacity") {
            health.maximumCapacity = min(100, Int((Double(full) / Double(design) * 100).rounded()))
        }
        if let millivolts = int("Voltage"), let amperage = props["InstantAmperage"] as? Int ?? props["Amperage"] as? Int {
            // Amperage is a signed 64-bit value that arrives as Int; negative while discharging.
            let watts = -Double(millivolts) * Double(amperage) / 1_000_000
            health.watts = abs(watts) < 0.5 ? 0 : watts
        }
        if let raw = int("Temperature") ?? int("VirtualTemperature"), raw > 0 {
            health.temperature = Double(raw) / 100
        }
        return health
    }
}

/// IOKit calls this on the main run loop, where the source was added.
private nonisolated func powerSourcesChanged(_ context: UnsafeMutableRawPointer?) {
    MainActor.assumeIsolated {
        BatteryMonitor.active?.update(notify: true)
    }
}
