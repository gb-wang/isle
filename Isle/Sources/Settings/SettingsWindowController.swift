import AppKit
import SwiftUI

final class SettingsWindowController: NSObject, NSWindowDelegate {
    private let model: NotchModel
    private let systemHUD: SystemHUD
    private let recorder: ScreenTimeRecorder
    private let navigation = SettingsNavigation()
    private var window: NSWindow?

    init(model: NotchModel, systemHUD: SystemHUD, recorder: ScreenTimeRecorder) {
        self.model = model
        self.systemHUD = systemHUD
        self.recorder = recorder
    }

    private var calendar: BtdCalendar { model.calendar }

    func show(_ pane: SettingsPane? = nil) {
        if let pane { navigation.pane = pane }
        if window == nil {
            let hosting = NSHostingController(rootView: SettingsView(
                prefs: model.prefs, model: model, systemHUD: systemHUD, recorder: recorder, calendar: calendar, navigation: navigation
            ))
            hosting.sceneBridgingOptions = [.toolbars, .title]
            let window = NSWindow(contentViewController: hosting)
            window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
            window.toolbarStyle = .unified
            window.title = "\(AppInfo.name) Settings"
            window.setContentSize(NSSize(width: 720, height: 540))
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.center()
            self.window = window
        }
        model.close()
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }
}
