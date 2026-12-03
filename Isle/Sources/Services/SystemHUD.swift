import AppKit
import Observation
import os

private let log = Logger(subsystem: "com.gbwang.isle", category: "keys")

/// Takes over the volume and brightness keys when the user has allowed it,
/// and keeps track of Accessibility access.
@Observable
final class SystemHUD {
    private(set) var isAccessibilityTrusted = AXIsProcessTrusted()
    private(set) var isIntercepting = false

    @ObservationIgnored private let model: NotchModel
    @ObservationIgnored private let tap = MediaKeyTap()
    @ObservationIgnored private var accessPoll: Task<Void, Never>?

    init(model: NotchModel) {
        self.model = model
        tap.handler = { [weak self] press in self?.handle(press) ?? false }
    }

    private var wantsTap: Bool {
        let prefs = model.prefs
        return prefs.replaceSystemHUD && (prefs.showVolumeHUD || prefs.showBrightnessHUD)
    }

    func update() {
        let trusted = AXIsProcessTrusted()
        if trusted != isAccessibilityTrusted { isAccessibilityTrusted = trusted }

        let intercepting = wantsTap && trusted && tap.start()
        if !intercepting { tap.stop() }
        if intercepting != isIntercepting {
            isIntercepting = intercepting
            log.info("Media key tap \(intercepting ? "on" : "off", privacy: .public) (accessibility: \(trusted))")
        }

        if wantsTap, !trusted { waitForAccess() }
    }

    /// Shows the macOS prompt that leads to Accessibility settings.
    func requestAccess() {
        _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
        waitForAccess()
    }

    func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    /// Checks once a second until access is granted, then starts the tap.
    private func waitForAccess() {
        guard accessPoll == nil else { return }
        accessPoll = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                if AXIsProcessTrusted() {
                    self?.accessPoll = nil
                    self?.update()
                    return
                }
            }
        }
    }

    private func handle(_ press: MediaKeyPress) -> Bool {
        log.debug("\(String(describing: press.key), privacy: .public) down=\(press.isDown) repeat=\(press.isRepeat)")
        // Option alone opens the matching System Settings pane; leave that to macOS.
        if press.option, !press.shift { return false }
        let fine = press.option && press.shift
        let prefs = model.prefs

        switch press.key {
        case .volumeUp, .volumeDown, .mute:
            let volume = model.volume
            guard prefs.showVolumeHUD, volume.canSetVolume else { return false }
            guard press.isDown else { return true }
            switch press.key {
            case .mute:
                if press.isRepeat { return true }
                volume.toggleMute()
            case .volumeUp:
                volume.step(up: true, fine: fine)
            default:
                volume.step(up: false, fine: fine)
            }
            model.show(.hud(.volume))
            return true

        case .brightnessUp, .brightnessDown:
            let brightness = model.brightness
            guard prefs.showBrightnessHUD, brightness.canControl else { return false }
            guard press.isDown else { return true }
            brightness.step(up: press.key == .brightnessUp, fine: fine)
            model.show(.hud(.brightness))
            return true
        }
    }
}
