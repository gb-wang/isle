import AppKit
import IOBluetooth
import IOKit
import Observation
import os

private let log = Logger(subsystem: "com.gbwang.isle", category: "bluetooth")

enum DeviceKind: Equatable {
    case headphones, speaker, mouse, keyboard, trackpad, phone, tablet, watch, computer, controller, other
}

struct BatteryPart: Equatable, Identifiable {
    /// "Left", "Right" or "Case" for earbuds; nil for a single battery.
    var label: String?
    var percent: Int
    var id: String { label ?? "battery" }
}

struct BluetoothDevice: Identifiable, Equatable {
    /// The Bluetooth address, lowercased with dashes.
    let id: String
    var name: String
    var kind: DeviceKind
    var symbol: String
    var isConnected: Bool
    /// Classic devices such as headphones, which the Mac connects to. Phones,
    /// watches and most mice use Bluetooth LE and connect on their own.
    var canConnect: Bool
    var batteries: [BatteryPart]

    /// One number for the device: the lower earbud, not counting the case.
    var battery: Int? {
        batteries.filter { $0.label != "Case" }.map(\.percent).min() ?? batteries.first?.percent
    }
}

/// Paired Bluetooth devices, connected or not, with battery levels where macOS
/// has them: headphones that report one, and keyboards, mice and trackpads.
/// It also connects and disconnects classic devices.
@Observable
final class BluetoothMonitor: NSObject {
    /// Every paired device, connected ones first.
    private(set) var devices: [BluetoothDevice] = []
    /// Devices Isle is connecting to right now.
    private(set) var connecting: Set<String> = []

    var connected: [BluetoothDevice] { devices.filter(\.isConnected) }

    /// Called with the activity to show, and whether it only adds detail
    /// (a battery level) to one already on screen.
    @ObservationIgnored var onEvent: ((BluetoothActivity, Bool) -> Void)?

    @ObservationIgnored private var connectNotification: IOBluetoothUserNotification?
    @ObservationIgnored private var disconnectNotifications: [String: IOBluetoothUserNotification] = [:]
    @ObservationIgnored private let startedAt = Date()
    /// Device types from System Information, for LE devices whose names and classes say nothing.
    @ObservationIgnored private var reportedKinds: [String: DeviceKind] = [:]
    @ObservationIgnored private var kindsCheckedAt: Date?
    @ObservationIgnored private var isCheckingKinds = false
    /// The devices last seen connected, to tell what connected or left since.
    /// Nil until the first look, so the ones already connected at launch aren't news.
    @ObservationIgnored private var knownConnected: Set<String>?
    @ObservationIgnored private var pollTask: Task<Void, Never>?
    /// What was last said about each device, so the notification and the next look
    /// don't both announce the same change.
    @ObservationIgnored private var lastAnnounced: [String: (connected: Bool, at: Date)] = [:]

    func start() {
        guard connectNotification == nil else { return }
        connectNotification = IOBluetoothDevice.register(
            forConnectNotifications: self, selector: #selector(deviceDidConnect(_:device:))
        )
        refresh()
        // IOBluetooth announces classic devices only; LE mice, keyboards and
        // headsets connect silently. A quick look at who is connected catches them.
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(3))
                self?.pollConnections()
            }
        }
    }

    func refresh() {
        let paired = (IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice]) ?? []
        let hidLevels = Self.hidBatteryLevels()
        let described = paired.map { describe($0, hidLevels: hidLevels) }
        let sorted = described.filter(\.isConnected) + described.filter { !$0.isConnected }
        if sorted != devices { devices = sorted }
        if described.contains(where: { $0.kind == .other }) { checkReportedKinds() }
        announceChanges()
    }

    /// Only the connected set, which is cheap; the full refresh when it changed.
    private func pollConnections() {
        let paired = (IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice]) ?? []
        let connected = Set(paired.filter { $0.isConnected() }.map { Self.normalize($0.addressString ?? "") })
        if connected != knownConnected { refresh() }
    }

    /// Announces devices that connected or disconnected since the last look.
    private func announceChanges() {
        let connected = Set(devices.filter(\.isConnected).map(\.id))
        guard let known = knownConnected else {
            knownConnected = connected
            return
        }
        for device in devices where connected.contains(device.id) && !known.contains(device.id) {
            announce(device, connected: true)
        }
        for id in known.subtracting(connected) {
            if let device = devices.first(where: { $0.id == id }) { announce(device, connected: false) }
        }
        knownConnected = connected
    }

    /// Phones, tablets, watches and Macs come and go over LE all day for Handoff and
    /// such; only accessories are worth a peek.
    private static func isAnnounced(_ kind: DeviceKind) -> Bool {
        ![.phone, .tablet, .watch, .computer].contains(kind)
    }

    private func announce(_ device: BluetoothDevice, connected: Bool) {
        guard Self.isAnnounced(device.kind) else { return }
        if let last = lastAnnounced[device.id], last.connected == connected,
           Date().timeIntervalSince(last.at) < 10 { return }
        lastAnnounced[device.id] = (connected, .now)
        log.info("\(device.name, privacy: .public) \(connected ? "connected" : "disconnected", privacy: .public)")
        onEvent?(BluetoothActivity(
            name: device.name, symbol: device.symbol, connected: connected,
            battery: connected ? device.battery : nil
        ), false)
        guard connected, device.battery == nil else { return }

        // Battery levels usually arrive a moment after the connection.
        let id = device.id
        Task { [weak self] in
            for _ in 0..<4 {
                try? await Task.sleep(for: .seconds(0.8))
                guard let self else { return }
                let paired = (IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice]) ?? []
                guard let target = paired.first(where: { Self.normalize($0.addressString ?? "") == id }) else { return }
                let described = self.describe(target, hidLevels: Self.hidBatteryLevels())
                if let battery = described.battery {
                    self.refresh()
                    self.onEvent?(BluetoothActivity(
                        name: device.name, symbol: device.symbol, connected: true, battery: battery
                    ), true)
                    return
                }
            }
        }
    }

    // MARK: Connecting

    func connect(_ device: BluetoothDevice) {
        guard device.canConnect, !device.isConnected, !connecting.contains(device.id),
              let target = IOBluetoothDevice(addressString: device.id) else { return }
        connecting.insert(device.id)
        // Returns at once; connectionComplete(_:status:) follows.
        guard target.openConnection(self) == kIOReturnSuccess else {
            connecting.remove(device.id)
            return
        }
        let id = device.id
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(20))
            guard let self, self.connecting.contains(id) else { return }
            self.connecting.remove(id)
            self.refresh()
        }
    }

    func disconnect(_ device: BluetoothDevice) {
        guard device.canConnect, let target = IOBluetoothDevice(addressString: device.id), target.isConnected() else { return }
        target.closeConnection()
        refresh()
    }

    // IOBluetooth calls these on a CoreBluetooth queue, not the main thread.
    // They hand the objects to the main thread and don't touch them again.

    @objc nonisolated func connectionComplete(_ device: IOBluetoothDevice, status: IOReturn) {
        nonisolated(unsafe) let device = device
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.connecting.remove(Self.normalize(device.addressString ?? ""))
                self.refresh()
            }
        }
    }

    @objc private nonisolated func deviceDidConnect(_ notification: IOBluetoothUserNotification, device: IOBluetoothDevice) {
        nonisolated(unsafe) let device = device
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated { self?.handleConnect(device) }
        }
    }

    @objc private nonisolated func deviceDidDisconnect(_ notification: IOBluetoothUserNotification, device: IOBluetoothDevice) {
        nonisolated(unsafe) let notification = notification
        nonisolated(unsafe) let device = device
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated { self?.handleDisconnect(notification, device: device) }
        }
    }

    private func handleConnect(_ device: IOBluetoothDevice) {
        let id = Self.normalize(device.addressString ?? "")
        connecting.remove(id)
        disconnectNotifications[id]?.unregister()
        disconnectNotifications[id] = device.register(
            forDisconnectNotification: self, selector: #selector(deviceDidDisconnect(_:device:))
        )
        refresh()

        // Registering reports every device already connected; those aren't news.
        // A device not yet listed as connected is announced here, once.
        guard Date().timeIntervalSince(startedAt) > 3, knownConnected?.contains(id) == false else { return }
        announce(describe(device, hidLevels: Self.hidBatteryLevels()), connected: true)
    }

    private func handleDisconnect(_ notification: IOBluetoothUserNotification, device: IOBluetoothDevice) {
        let id = Self.normalize(device.addressString ?? "")
        notification.unregister()
        disconnectNotifications[id] = nil
        let described = describe(device, hidLevels: [:])
        refresh()
        // The device may still read as connected for a moment; say so once either way.
        guard knownConnected?.contains(id) == true else { return }
        var gone = described
        gone.isConnected = false
        announce(gone, connected: false)
    }

    // MARK: Device details

    private func describe(_ device: IOBluetoothDevice, hidLevels: [String: Int]) -> BluetoothDevice {
        let id = Self.normalize(device.addressString ?? UUID().uuidString)
        let name = device.name ?? "Bluetooth device"
        let kind = kind(of: device, id: id)
        let isConnected = device.isConnected()
        let isLowEnergy = device.responds(to: NSSelectorFromString("isLowEnergyDevice"))
            && (device.value(forKey: "isLowEnergyDevice") as? Bool ?? false)
        return BluetoothDevice(
            id: id,
            name: name,
            kind: kind,
            symbol: Self.symbol(for: kind, name: name),
            isConnected: isConnected,
            canConnect: !isLowEnergy && ![.phone, .tablet, .watch, .computer].contains(kind),
            batteries: isConnected ? Self.batteries(of: device, hidLevel: hidLevels[id]) : []
        )
    }

    private func kind(of device: IOBluetoothDevice, id: String) -> DeviceKind {
        let name = (device.name ?? "").lowercased()
        if name.contains("airpods") || name.contains("beats") || name.contains("headphone") { return .headphones }
        if name.contains("trackpad") { return .trackpad }
        if name.contains("mouse") { return .mouse }
        if name.contains("keyboard") { return .keyboard }
        if name.contains("iphone") { return .phone }
        if name.contains("ipad") { return .tablet }
        if name.contains("watch") { return .watch }
        if ["macbook", "imac", "mac mini", "mac studio", "mac pro"].contains(where: name.contains) { return .computer }
        if ["controller", "dualsense", "dualshock", "xbox"].contains(where: name.contains) { return .controller }

        let minor = Int(device.deviceClassMinor)
        switch Int(device.deviceClassMajor) {
        case 0x01: return .computer
        case 0x02: return .phone
        case 0x04: return minor == 0x05 || minor == 0x07 ? .speaker : .headphones
        case 0x05:
            if minor & 0x10 != 0 { return .keyboard }
            if minor & 0x20 != 0 { return .mouse }
            if minor & 0x0F == 0x01 || minor & 0x0F == 0x02 { return .controller }
            return .keyboard
        case 0x07: return .watch
        default: return reportedKinds[id] ?? .other
        }
    }

    /// LE devices have no Bluetooth class, so ask System Information what they are,
    /// in the background and at most every two minutes.
    private func checkReportedKinds() {
        guard !isCheckingKinds, kindsCheckedAt.map({ Date().timeIntervalSince($0) > 120 }) ?? true else { return }
        isCheckingKinds = true
        Task { [weak self] in
            let kinds = await Self.systemProfilerKinds()
            guard let self else { return }
            self.isCheckingKinds = false
            self.kindsCheckedAt = .now
            guard kinds != self.reportedKinds else { return }
            self.reportedKinds = kinds
            self.refresh()
        }
    }

    @concurrent nonisolated private static func systemProfilerKinds() async -> [String: DeviceKind] {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/system_profiler")
        process.arguments = ["SPBluetoothDataType", "-json"]
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return [:] }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()

        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let controller = (root["SPBluetoothDataType"] as? [[String: Any]])?.first else { return [:] }
        var kinds: [String: DeviceKind] = [:]
        for group in ["device_connected", "device_not_connected"] {
            for entry in controller[group] as? [[String: Any]] ?? [] {
                for case let properties as [String: Any] in entry.values {
                    guard let address = properties["device_address"] as? String,
                          let type = (properties["device_minorType"] as? String)?.lowercased() else { continue }
                    let kind: DeviceKind? = switch type {
                    case _ where type.contains("headset") || type.contains("headphone") || type.contains("earbud"): .headphones
                    case _ where type.contains("speaker"): .speaker
                    case "mouse": .mouse
                    case "keyboard": .keyboard
                    case "trackpad": .trackpad
                    case "gamepad", "joystick": .controller
                    case "phone", "smartphone": .phone
                    default: nil
                    }
                    if let kind { kinds[normalize(address)] = kind }
                }
            }
        }
        return kinds
    }

    nonisolated private static func normalize(_ address: String) -> String {
        address.lowercased().replacingOccurrences(of: ":", with: "-")
    }

    /// Headphones report battery through private IOBluetoothDevice properties;
    /// keyboards, mice and trackpads through the IORegistry.
    private static func batteries(of device: IOBluetoothDevice, hidLevel: Int?) -> [BatteryPart] {
        func level(_ key: String) -> Int? {
            guard device.responds(to: NSSelectorFromString(key)),
                  let value = device.value(forKey: key) as? NSNumber,
                  value.intValue > 0 else { return nil }
            return min(value.intValue, 100)
        }
        if let single = level("batteryPercentSingle") { return [BatteryPart(percent: single)] }
        var parts: [BatteryPart] = []
        if let left = level("batteryPercentLeft") { parts.append(BatteryPart(label: "Left", percent: left)) }
        if let right = level("batteryPercentRight") { parts.append(BatteryPart(label: "Right", percent: right)) }
        if parts.isEmpty, let combined = level("batteryPercentCombined") { parts.append(BatteryPart(percent: combined)) }
        if !parts.isEmpty, let box = level("batteryPercentCase") { parts.append(BatteryPart(label: "Case", percent: box)) }
        if parts.isEmpty, let hidLevel { parts.append(BatteryPart(percent: hidLevel)) }
        return parts
    }

    /// Battery levels of keyboards, mice and trackpads, by Bluetooth address.
    private static func hidBatteryLevels() -> [String: Int] {
        var levels: [String: Int] = [:]
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(
            kIOMainPortDefault, IOServiceMatching("AppleDeviceManagementHIDEventService"), &iterator
        ) == KERN_SUCCESS else { return levels }
        defer { IOObjectRelease(iterator) }

        var service = IOIteratorNext(iterator)
        while service != 0 {
            defer {
                IOObjectRelease(service)
                service = IOIteratorNext(iterator)
            }
            func property(_ key: String) -> Any? {
                IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
            }
            if let percent = property("BatteryPercent") as? Int, let address = property("DeviceAddress") as? String {
                levels[normalize(address)] = percent
            }
        }
        return levels
    }

    private static func symbol(for kind: DeviceKind, name: String) -> String {
        let name = name.lowercased()
        switch kind {
        case .headphones:
            if name.contains("airpods max") { return SymbolName.first("airpods.max", "airpodsmax", "headphones") }
            if name.contains("airpods pro") { return SymbolName.first("airpods.pro", "airpodspro", "airpods") }
            if name.contains("airpods") { return SymbolName.first("airpods", "headphones") }
            if name.contains("beats") { return SymbolName.first("beats.headphones", "headphones") }
            return "headphones"
        case .speaker: return "hifispeaker.fill"
        case .mouse:
            return name.contains("magic")
                ? SymbolName.first("magicmouse.fill", "computermouse.fill")
                : SymbolName.first("computermouse.fill", "magicmouse.fill")
        case .keyboard: return "keyboard.fill"
        case .trackpad: return SymbolName.first("rectangle.and.hand.point.up.left.fill", "hand.point.up.left.fill")
        case .phone: return "iphone"
        case .tablet: return "ipad"
        case .watch: return "applewatch"
        case .computer: return "laptopcomputer"
        case .controller: return "gamecontroller.fill"
        case .other: return SymbolName.first("dot.radiowaves.left.and.right", "antenna.radiowaves.left.and.right")
        }
    }
}
