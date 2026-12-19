import AppKit
import OSLog
import SwiftUI

/// The launcher in the middle of the screen (⌘Space by default): the notch's own
/// LauncherModel, drawn bigger, with a preview of the selected row. Like the notch, it's a
/// non-activating panel, so the app in front stays in front and gets the keyboard back
/// when it closes (and the paste lands there).
final class CenterLauncherController {
    /// The glass, plus room around it for its shadow.
    static let contentSize = CGSize(width: 750, height: 474)
    static let margin: CGFloat = 40

    private let launcher: LauncherModel
    private let prefs: Preferences
    private let panel: CenterLauncherPanel
    private var hotKey: GlobalHotKey?
    private var monitors: [Any] = []
    private var observers: [NSObjectProtocol] = []
    private let log = Logger(subsystem: "com.gbwang.isle", category: "launcher")

    private(set) var isShown = false
    /// Called just before it shows, so the notch's launcher can close (they share one model).
    var willShow: () -> Void = {}

    init(launcher: LauncherModel, prefs: Preferences) {
        self.launcher = launcher
        self.prefs = prefs
        let size = CGSize(width: Self.contentSize.width + Self.margin * 2, height: Self.contentSize.height + Self.margin * 2)
        panel = CenterLauncherPanel(contentRect: CGRect(origin: .zero, size: size))
        let host = CenterLauncherHostingView(rootView: CenterLauncherView(launcher: launcher, prefs: prefs))
        host.sizingOptions = []
        host.frame = CGRect(origin: .zero, size: size)
        host.autoresizingMask = [.width, .height]
        panel.contentView = host
        panel.keyHandler = { [weak self] event in self?.keyDown(event) ?? false }
        hotKey = GlobalHotKey(number: 13) { [weak self] in self?.toggle(.root) }

        // A click in another app, or another app coming forward (⌘Tab), puts it away.
        if let outside = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown], handler: { [weak self] _ in
            MainActor.assumeIsolated { self?.hide(because: "click elsewhere") }
        }) {
            monitors.append(outside)
        }
        observers.append(NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] notification in
            let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            MainActor.assumeIsolated {
                guard app?.processIdentifier != getpid() else { return }
                self?.hide(because: "\(app?.localizedName ?? "another app") came forward")
            }
        })
        observers.append(NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.hide(because: "screens changed") }
        })
    }

    /// Registers the shortcut from Settings. Returns the one it took, so the notch's
    /// launcher doesn't register the same keys.
    @discardableResult
    func applyShortcut() -> HotKeyCombo? {
        let combo = HotKeyCombo(setting: prefs.centerLauncherShortcut)
        if prefs.isRecordingShortcut {
            hotKey?.set(nil)
            return combo
        }
        guard let combo else {
            hotKey?.set(nil)
            hide()
            return nil
        }
        if hotKey?.set(combo) == true {
            log.info("center launcher shortcut \(combo.title, privacy: .public) registered")
        } else {
            log.error("center launcher shortcut \(combo.title, privacy: .public) is taken by another app")
        }
        return combo
    }

    func setHiddenFromScreenCapture(_ hidden: Bool) {
        panel.sharingType = hidden ? .none : .readOnly
    }

    /// A shortcut: shows it on that screen, or puts it away if that's what shows.
    func toggle(_ screen: LauncherScreen) {
        if isShown, launcher.screen == screen || screen == .root {
            hide()
        } else {
            show(screen)
        }
    }

    func show(_ screen: LauncherScreen = .root) {
        if !isShown { willShow() }
        launcher.isCentered = true
        launcher.prepare(screen)
        guard !isShown else { return }
        isShown = true
        log.debug("center launcher shown")
        place()
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        panel.makeKey()
        // A login item's first key request can be dropped; ask again next turn.
        Task { @MainActor in if self.isShown, !self.panel.isKeyWindow { self.panel.makeKey() } }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = Motion.reduced ? 0 : 0.14
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().alphaValue = 1
        }
    }

    /// Instant, so a paste that follows lands in the app in front.
    func hide(because reason: String = "closed") {
        guard isShown else { return }
        log.debug("center launcher hidden: \(reason, privacy: .public)")
        isShown = false
        if panel.isKeyWindow { panel.resignKey() }
        panel.orderOut(nil)
        launcher.hidden()
        launcher.isCentered = false
    }

    /// On the screen with the pointer, a little above the middle, where Spotlight sits.
    private func place() {
        let mouse = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) ?? NSScreen.main else { return }
        let visible = screen.visibleFrame
        let size = panel.frame.size
        let top = visible.maxY - visible.height * 0.2 + Self.margin
        panel.setFrameOrigin(CGPoint(
            x: (visible.midX - size.width / 2).rounded(),
            y: max(visible.minY, top - size.height).rounded()
        ))
    }

    private func keyDown(_ event: NSEvent) -> Bool {
        guard isShown else { return false }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let code = Int(event.keyCode)
        if code == 40, flags == .command { // ⌘K
            launcher.showsActions = !launcher.showsActions && !launcher.actionEntries.isEmpty
            return true
        }
        // The ⌘K menu takes the arrows, Return and Esc while it's open.
        if launcher.showsActions {
            let count = launcher.actionEntries.count
            switch code {
            case 125: launcher.actionSelection = (launcher.actionSelection + 1) % max(count, 1)
            case 126: launcher.actionSelection = (launcher.actionSelection - 1 + max(count, 1)) % max(count, 1)
            case 36, 76: launcher.runSelectedAction()
            case 53: launcher.showsActions = false
            default: return false
            }
            return true
        }
        switch code {
        case 53: // Esc: clears, goes back, then closes.
            if !launcher.escape() { hide() }
            return true
        case 13 where flags == .command: // ⌘W
            hide()
            return true
        default:
            return launcher.handleKey(event, in: panel)
        }
    }
}

/// A borderless, transparent panel that takes the keyboard without making Isle the
/// active app. Clicks on its transparent edges fall through to what's behind.
final class CenterLauncherPanel: NSPanel {
    init(contentRect: CGRect) {
        super.init(contentRect: contentRect, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isFloatingPanel = true
        level = .modalPanel
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        isMovable = false
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        animationBehavior = .none
        appearance = NSAppearance(named: .darkAqua)
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    /// The launcher's keys (Esc, arrows, Return), before the search field sees them. True when handled.
    var keyHandler: ((NSEvent) -> Bool)?

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, let keyHandler, keyHandler(event) { return }
        super.sendEvent(event)
    }
}

/// Lets the first click on a button work even though Isle isn't the active app.
final class CenterLauncherHostingView: NSHostingView<CenterLauncherView> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
