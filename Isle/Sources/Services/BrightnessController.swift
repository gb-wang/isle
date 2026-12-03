import CoreGraphics
import Foundation
import Observation

private typealias GetBrightnessFunction = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
private typealias SetBrightnessFunction = @convention(c) (CGDirectDisplayID, Float) -> Int32

/// Reads and sets the built-in display's brightness through the private
/// DisplayServices framework, which is what the brightness keys use.
@Observable
final class BrightnessController {
    private(set) var brightness: Float = 0

    @ObservationIgnored private let getBrightness: GetBrightnessFunction?
    @ObservationIgnored private let setBrightness: SetBrightnessFunction?

    init() {
        let handle = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_LAZY)
        getBrightness = handle.flatMap { dlsym($0, "DisplayServicesGetBrightness") }
            .map { unsafeBitCast($0, to: GetBrightnessFunction.self) }
        setBrightness = handle.flatMap { dlsym($0, "DisplayServicesSetBrightness") }
            .map { unsafeBitCast($0, to: SetBrightnessFunction.self) }
        refresh()
    }

    /// False with the lid closed, or on Macs without a built-in display.
    var canControl: Bool {
        getBrightness != nil && setBrightness != nil && builtInDisplay != nil
    }

    func refresh() {
        guard let getBrightness, let display = builtInDisplay else { return }
        var value: Float = 0
        if getBrightness(display, &value) == 0 {
            brightness = value
        }
    }

    /// Moves one step of 16, or of 64 for fine steps, like the brightness keys do.
    func step(up: Bool, fine: Bool) {
        refresh()
        let steps: Float = fine ? 64 : 16
        let next = ((brightness * steps).rounded() + (up ? 1 : -1)) / steps
        set(min(1, max(0, next)))
    }

    func set(_ value: Float) {
        guard let setBrightness, let display = builtInDisplay else { return }
        if setBrightness(display, value) == 0 {
            brightness = value
        }
    }

    private var builtInDisplay: CGDirectDisplayID? {
        var displays = [CGDirectDisplayID](repeating: 0, count: 16)
        var count: UInt32 = 0
        guard CGGetActiveDisplayList(16, &displays, &count) == .success else { return nil }
        return displays.prefix(Int(count)).first { CGDisplayIsBuiltin($0) != 0 }
    }
}
