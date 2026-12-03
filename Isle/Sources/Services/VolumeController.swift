import AudioToolbox
import CoreAudio
import Foundation
import Observation

/// Reads, sets and watches the default output device's volume and mute state.
@Observable
final class VolumeController {
    private(set) var volume: Float = 0
    private(set) var isMuted = false
    private(set) var deviceName = ""
    private(set) var transportType: UInt32 = 0
    private(set) var canSetVolume = false

    /// Called when the volume or mute state changes, from any source.
    @ObservationIgnored var onChange: (() -> Void)?

    @ObservationIgnored private var deviceID = AudioObjectID(kAudioObjectUnknown)
    @ObservationIgnored private var deviceListeners: [(AudioObjectPropertyAddress, AudioObjectPropertyListenerBlock)] = []
    @ObservationIgnored private var deviceChangedAt = Date.distantPast

    init() {
        var address = Self.address(kAudioHardwarePropertyDefaultOutputDevice, scope: kAudioObjectPropertyScopeGlobal)
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, .main) { [weak self] _, _ in
            MainActor.assumeIsolated { self?.attachToDefaultDevice() }
        }
        attachToDefaultDevice()
    }

    /// Moves one step of 16, or of 64 for fine steps, like the volume keys do.
    func step(up: Bool, fine: Bool) {
        let steps: Float = fine ? 64 : 16
        let next = ((volume * steps).rounded() + (up ? 1 : -1)) / steps
        setVolume(min(1, max(0, next)))
    }

    func setVolume(_ value: Float) {
        guard set(kAudioHardwareServiceDeviceProperty_VirtualMainVolume, Float32(value)) else { return }
        volume = value
        if isMuted, value > 0 {
            setMuted(false)
        }
    }

    func toggleMute() {
        setMuted(!isMuted)
    }

    func setMuted(_ muted: Bool) {
        if set(kAudioDevicePropertyMute, UInt32(muted ? 1 : 0)) {
            isMuted = muted
        }
    }

    /// An SF Symbol for the current output device.
    var outputSymbol: String {
        let name = deviceName.lowercased()
        if name.contains("airpods max") { return SymbolName.first("airpods.max", "airpodsmax", "headphones") }
        if name.contains("airpods pro") { return SymbolName.first("airpods.pro", "airpodspro", "airpods") }
        if name.contains("airpods") { return SymbolName.first("airpods", "headphones") }
        switch transportType {
        case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE: return "headphones"
        case kAudioDeviceTransportTypeAirPlay: return "airplayaudio"
        case kAudioDeviceTransportTypeHDMI, kAudioDeviceTransportTypeDisplayPort: return "tv"
        case kAudioDeviceTransportTypeBuiltIn: return "laptopcomputer"
        default: return "hifispeaker.fill"
        }
    }

    // MARK: Device tracking

    private func attachToDefaultDevice() {
        for (address, block) in deviceListeners {
            var address = address
            AudioObjectRemovePropertyListenerBlock(deviceID, &address, .main, block)
        }
        deviceListeners.removeAll()

        deviceID = Self.defaultOutputDevice()
        deviceChangedAt = .now
        guard deviceID != kAudioObjectUnknown else { return }

        for selector in [kAudioHardwareServiceDeviceProperty_VirtualMainVolume, kAudioDevicePropertyMute] {
            var address = Self.address(selector, scope: kAudioDevicePropertyScopeOutput)
            guard AudioObjectHasProperty(deviceID, &address) else { continue }
            let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
                MainActor.assumeIsolated { self?.refresh(notify: true) }
            }
            if AudioObjectAddPropertyListenerBlock(deviceID, &address, .main, block) == noErr {
                deviceListeners.append((address, block))
            }
        }
        deviceName = readName() ?? "Output"
        transportType = get(kAudioDevicePropertyTransportType, scope: kAudioObjectPropertyScopeGlobal, as: UInt32.self) ?? 0
        refresh(notify: false)
    }

    private func refresh(notify: Bool) {
        let oldVolume = volume
        let oldMuted = isMuted
        volume = get(kAudioHardwareServiceDeviceProperty_VirtualMainVolume, as: Float32.self) ?? 0
        isMuted = (get(kAudioDevicePropertyMute, as: UInt32.self) ?? 0) != 0
        canSetVolume = isSettable(kAudioHardwareServiceDeviceProperty_VirtualMainVolume)
        // A newly connected device often reports its volume once; that isn't a change worth showing.
        let changed = abs(oldVolume - volume) > 0.001 || oldMuted != isMuted
        if notify, changed, Date.now.timeIntervalSince(deviceChangedAt) > 1 {
            onChange?()
        }
    }

    // MARK: Core Audio helpers

    private static func address(
        _ selector: AudioObjectPropertySelector,
        scope: AudioObjectPropertyScope = kAudioDevicePropertyScopeOutput
    ) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    private static func defaultOutputDevice() -> AudioObjectID {
        var address = address(kAudioHardwarePropertyDefaultOutputDevice, scope: kAudioObjectPropertyScopeGlobal)
        var id = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &id)
        return status == noErr ? id : AudioObjectID(kAudioObjectUnknown)
    }

    private func get<T>(
        _ selector: AudioObjectPropertySelector,
        scope: AudioObjectPropertyScope = kAudioDevicePropertyScopeOutput,
        as type: T.Type
    ) -> T? where T: Numeric & BitwiseCopyable {
        var address = Self.address(selector, scope: scope)
        guard deviceID != kAudioObjectUnknown, AudioObjectHasProperty(deviceID, &address) else { return nil }
        var value: T = 0
        var size = UInt32(MemoryLayout<T>.size)
        let status = AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &value)
        return status == noErr ? value : nil
    }

    private func isSettable(_ selector: AudioObjectPropertySelector) -> Bool {
        var address = Self.address(selector)
        var settable: DarwinBoolean = false
        guard deviceID != kAudioObjectUnknown, AudioObjectHasProperty(deviceID, &address),
              AudioObjectIsPropertySettable(deviceID, &address, &settable) == noErr else { return false }
        return settable.boolValue
    }

    private func set<T: BitwiseCopyable>(_ selector: AudioObjectPropertySelector, _ value: T) -> Bool {
        guard isSettable(selector) else { return false }
        var address = Self.address(selector)
        var value = value
        return AudioObjectSetPropertyData(deviceID, &address, 0, nil, UInt32(MemoryLayout<T>.size), &value) == noErr
    }

    private func readName() -> String? {
        var address = Self.address(kAudioObjectPropertyName, scope: kAudioObjectPropertyScopeGlobal)
        var name: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        let status = AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &name)
        guard status == noErr, let name else { return nil }
        return name.takeRetainedValue() as String
    }
}
