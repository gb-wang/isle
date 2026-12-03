import Foundation
import IOKit.ps
import Observation

/// The internal battery's charge and power source, with an event when the
/// charger is plugged in or the charge drops to the warning level.
@Observable
final class BatteryMonitor {
    private(set) var percent = 100
    private(set) var isCharging = false
    private(set) var isPluggedIn = false
    private(set) var hasBattery = false
    private(set) var isLowPowerMode = ProcessInfo.processInfo.isLowPowerModeEnabled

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

            let wasPluggedIn = isPluggedIn
            let oldPercent = percent
            hasBattery = true
            percent = newPercent
            isPluggedIn = pluggedIn
            isCharging = charging

            guard notify else { return }
            if pluggedIn, !wasPluggedIn {
                onEvent?(.charging)
            } else if !pluggedIn {
                let threshold = prefs.lowBatteryThreshold
                if newPercent <= threshold, oldPercent > threshold {
                    onEvent?(.lowBattery)
                }
            }
            return
        }
        hasBattery = false
    }
}

/// IOKit calls this on the main run loop, where the source was added.
private nonisolated func powerSourcesChanged(_ context: UnsafeMutableRawPointer?) {
    MainActor.assumeIsolated {
        BatteryMonitor.active?.update(notify: true)
    }
}
