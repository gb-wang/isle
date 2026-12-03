import AppKit
import CoreGraphics

nonisolated enum MediaKey: Sendable {
    case volumeUp, volumeDown, mute, brightnessUp, brightnessDown
}

/// A volume or brightness key event, read from an NX_SYSDEFINED event.
nonisolated struct MediaKeyPress: Sendable {
    let key: MediaKey
    let isDown: Bool
    let isRepeat: Bool
    let option: Bool
    let shift: Bool

    init?(event: CGEvent, type: CGEventType) {
        // NX_SYSDEFINED events with subtype 8 (NX_SUBTYPE_AUX_CONTROL_BUTTONS) carry the media keys.
        guard type.rawValue == 14, let nsEvent = NSEvent(cgEvent: event), nsEvent.subtype.rawValue == 8 else {
            return nil
        }
        let data = nsEvent.data1
        switch (data & 0xFFFF_0000) >> 16 {
        case 0: key = .volumeUp          // NX_KEYTYPE_SOUND_UP
        case 1: key = .volumeDown        // NX_KEYTYPE_SOUND_DOWN
        case 2: key = .brightnessUp      // NX_KEYTYPE_BRIGHTNESS_UP
        case 3: key = .brightnessDown    // NX_KEYTYPE_BRIGHTNESS_DOWN
        case 7: key = .mute              // NX_KEYTYPE_MUTE
        default: return nil
        }
        let flags = data & 0xFFFF
        isDown = (flags & 0xFF00) >> 8 == 0xA
        isRepeat = flags & 0x1 == 1
        option = event.flags.contains(.maskAlternate)
        shift = event.flags.contains(.maskShift)
    }
}

/// Intercepts the volume and brightness keys with a CGEvent tap, so Isle can
/// act on them and macOS doesn't draw its own indicator. Needs Accessibility access.
final class MediaKeyTap {
    fileprivate static weak var active: MediaKeyTap?

    /// Returns true to swallow the event.
    var handler: (MediaKeyPress) -> Bool = { _ in false }

    private var port: CFMachPort?
    private var source: CFRunLoopSource?

    var isRunning: Bool { port != nil }

    /// Returns false when the tap can't be created, usually for lack of Accessibility access.
    @discardableResult
    func start() -> Bool {
        if port != nil { return true }
        guard let port = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: CGEventMask(1) << 14,
            callback: mediaKeyTapCallback,
            userInfo: nil
        ) else { return false }
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, port, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
        self.port = port
        self.source = source
        Self.active = self
        return true
    }

    func stop() {
        if let port {
            CGEvent.tapEnable(tap: port, enable: false)
            CFMachPortInvalidate(port)
        }
        if let source {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
        }
        port = nil
        source = nil
    }

    fileprivate func reenable() {
        if let port {
            CGEvent.tapEnable(tap: port, enable: true)
        }
    }

    fileprivate func handle(_ press: MediaKeyPress) -> Bool {
        handler(press)
    }
}

/// The tap's run loop source is on the main run loop, so this runs on the main thread.
private nonisolated func mediaKeyTapCallback(
    proxy: CGEventTapProxy, type: CGEventType, event: CGEvent, refcon: UnsafeMutableRawPointer?
) -> Unmanaged<CGEvent>? {
    if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
        MainActor.assumeIsolated { MediaKeyTap.active?.reenable() }
        return Unmanaged.passUnretained(event)
    }
    guard let press = MediaKeyPress(event: event, type: type) else {
        return Unmanaged.passUnretained(event)
    }
    let swallow = MainActor.assumeIsolated { MediaKeyTap.active?.handle(press) ?? false }
    return swallow ? nil : Unmanaged.passUnretained(event)
}
