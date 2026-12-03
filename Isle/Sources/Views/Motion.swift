import AppKit
import SwiftUI

/// Isle's one timing. Every transition (the notch opening and closing, tabs, rows coming
/// and going, rings, progress) takes the same 0.42 s, the notch's own open time, so the
/// whole island moves at one pace. All are springs without bounce except the notch
/// opening, which settles with a trace of one, as the Dynamic Island does. Springs pick
/// up from wherever an interrupted animation was, so a quick hover in and out never jumps.
///
/// Two things stay quicker on purpose: a button's press (it confirms the click) and the
/// volume and brightness bar (it follows the key as it's held).
enum Motion {
    static let duration = 0.42

    /// With Reduce Motion on: the same pace, no bounce, no scaling or blur.
    static var reduced: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    /// Everything that changes state: tabs, lists, rings, progress, the notch closing.
    static var standard: Animation { .smooth(duration: duration) }

    /// The notch growing open.
    static var open: Animation { reduced ? standard : .spring(duration: duration, bounce: 0.1) }

    /// A press: quick, so the button answers the finger.
    static let press = Animation.smooth(duration: 0.16)

    /// Live levels that track a held key.
    static let level = Animation.smooth(duration: 0.18)
}
