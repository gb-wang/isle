import AppKit
import SwiftUI

/// Places the notch panel on the notched screen and opens or closes the notch
/// as the pointer comes and goes.
final class NotchController {
    /// The smallest canvas, before the screen is known.
    static let canvasSize = CGSize(width: 760, height: 320)
    /// Room around the notch's shape for its shadow.
    private static let canvasMargin = CGSize(width: 80, height: 60)

    private let model: NotchModel
    private let panel: NotchPanel
    private var screen: NSScreen?
    private var monitors: [Any] = []
    private var observers: [NSObjectProtocol] = []
    private var transitionTask: Task<Void, Never>?
    private var isPointerInside = false
    private var canvas = NotchController.canvasSize
    /// Back from the full calendar, the day list stays open until the pointer comes to it
    /// (then hover rules again) or another click lands outside.
    private var holdsDayList = false
    /// Hidden with Esc: the notch stays shut until the pointer leaves and comes back.
    private var hiddenUntilLeave = false
    private var escapeKey: EscapeHotKey?

    init(model: NotchModel) {
        self.model = model
        panel = NotchPanel(contentRect: CGRect(origin: .zero, size: Self.canvasSize))

        let container = PointerTrackingView(frame: CGRect(origin: .zero, size: Self.canvasSize))
        let host = NotchHostingView(rootView: NotchView(model: model))
        host.sizingOptions = []
        host.frame = container.bounds
        host.autoresizingMask = [.width, .height]
        container.addSubview(host)
        panel.contentView = container
        container.onPointerEvent = { [weak self] in self?.updatePointer() }

        placeOnScreen()
        panel.orderFrontRegardless()
        installMonitors()
        trackFullCalendar()
        escapeKey = EscapeHotKey { [weak self] in self?.escape() }
        trackOpen()

        observers.append(NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.placeOnScreen() }
        })
        observers.append(NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.panel.orderFrontRegardless() }
        })
    }

    func setHiddenFromScreenCapture(_ hidden: Bool) {
        panel.sharingType = hidden ? .none : .readOnly
    }

    /// The built-in display when it has a notch, otherwise the main display.
    private static func preferredScreen() -> NSScreen? {
        NSScreen.screens.first { $0.safeAreaInsets.top > 0 } ?? NSScreen.screens.first
    }

    private func placeOnScreen() {
        guard let screen = Self.preferredScreen() else { return }
        self.screen = screen
        model.geometry = NotchGeometry(screen: screen)
        canvas = neededCanvas
        let frame = screen.frame
        panel.setFrame(CGRect(
            x: frame.midX - canvas.width / 2,
            y: frame.maxY - canvas.height,
            width: canvas.width,
            height: canvas.height
        ), display: true)
        updatePointer()
    }

    /// One canvas, big enough for the largest notch (the full calendar) and its shadow.
    /// It's transparent and lets every click through outside the notch, so its size
    /// costs nothing; resizing it as the notch grew made the notch jump down for a few
    /// frames, as the window moved before its content did.
    private var neededCanvas: CGSize {
        let largest = model.fullCalendarSize
        return CGSize(
            width: max(Self.canvasSize.width, largest.width + Self.canvasMargin.width),
            height: max(Self.canvasSize.height, largest.height + Self.canvasMargin.height)
        )
    }

    private var showsFullCalendar: Bool { model.isOpen && model.visibleTab == .fullCalendar }

    /// The full calendar takes the keyboard while it shows, so Esc reaches it; the panel
    /// is non-activating, so the app in front stays in front.
    private func trackFullCalendar() {
        withObservationTracking {
            _ = showsFullCalendar
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                if self.showsFullCalendar {
                    self.panel.acceptsKey = true
                    self.panel.makeKey()
                } else {
                    self.panel.acceptsKey = false
                    if self.panel.isKeyWindow { self.panel.resignKey() }
                }
                self.trackFullCalendar()
            }
        }
    }

    /// Esc belongs to the notch exactly while it's open.
    private func trackOpen() {
        withObservationTracking {
            _ = model.isOpen
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                self.escapeKey?.isEnabled = self.model.isOpen
                self.trackOpen()
            }
        }
    }

    /// Esc or a click outside: the full calendar goes back to the day list, and the day
    /// list held open that way closes.
    private func dismissFullCalendar() {
        if showsFullCalendar {
            model.tab = .calendar
            holdsDayList = true
        } else if holdsDayList {
            holdsDayList = false
        }
        updatePointer()
    }

    private func escape() {
        if showsFullCalendar {
            dismissFullCalendar()
            return
        }
        // Esc also lets go of a notch pinned open (islectl open, UI tests).
        model.isPinnedOpen = false
        holdsDayList = false
        hiddenUntilLeave = true
        transitionTask?.cancel()
        transitionTask = nil
        model.close()
        updatePointer()
    }

    private func installMonitors() {
        let events: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged, .leftMouseUp, .rightMouseUp]
        if let global = NSEvent.addGlobalMonitorForEvents(matching: events, handler: { [weak self] _ in
            self?.updatePointer()
        }) {
            monitors.append(global)
        }
        if let local = NSEvent.addLocalMonitorForEvents(matching: events, handler: { [weak self] event in
            self?.updatePointer()
            return event
        }) {
            monitors.append(local)
        }
        // Clicks elsewhere reach other apps, so only a global monitor sees them.
        if let outside = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown], handler: { [weak self] _ in
            guard let self, let screen = self.screen, !self.interactiveRect(on: screen).contains(NSEvent.mouseLocation) else { return }
            // The mirror goes with a click elsewhere; a playing teleprompter stays, since
            // you click in the call while you read.
            if self.model.isOpen, self.model.visibleTab == .mirror {
                self.escape()
                return
            }
            self.dismissFullCalendar()
        }) {
            monitors.append(outside)
        }
        // Esc: EscapeHotKey takes it while the notch is open. This catches it too when the
        // full calendar has the keyboard and the hot key couldn't be registered.
        if let escape = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { [weak self] event in
            guard event.keyCode == 53, let self, self.model.isOpen else { return event }
            self.escape()
            return nil
        }) {
            monitors.append(escape)
        }
    }

    /// Where the notch takes the pointer, in screen coordinates. The closed
    /// notch gets a few points of slack so it's easy to hit.
    private func interactiveRect(on screen: NSScreen) -> CGRect {
        let size = model.metrics.size
        var rect = CGRect(
            x: screen.frame.midX - size.width / 2,
            y: screen.frame.maxY - size.height,
            width: size.width,
            height: size.height + 2
        )
        if !model.isOpen {
            rect = rect.insetBy(dx: -4, dy: 0)
            rect.origin.y -= 4
            rect.size.height += 4
        }
        return rect
    }

    private func updatePointer() {
        guard let screen else { return }
        // Pinned open (UI tests, previews), the notch takes every click on its panel.
        let inside = model.isPinnedOpen || interactiveRect(on: screen).contains(NSEvent.mouseLocation)
        if panel.ignoresMouseEvents == inside {
            panel.ignoresMouseEvents = !inside
        }
        isPointerInside = inside
        if !model.isOpen { holdsDayList = false }
        if !inside { hiddenUntilLeave = false }
        if inside && !model.isPinnedOpen { holdsDayList = false }
        reconcile()
    }

    private var wantsOpen: Bool {
        if model.isPinnedOpen || showsFullCalendar || holdsDayList || model.holdsOpen { return true }
        if hiddenUntilLeave { return false }
        if isPointerInside {
            return model.isOpen || model.prefs.openOnHover
        }
        // Stay open while a drag that started inside (the scrubber) is still going.
        return model.isOpen && NSEvent.pressedMouseButtons != 0
    }

    private func reconcile() {
        guard wantsOpen != model.isOpen else {
            transitionTask?.cancel()
            transitionTask = nil
            return
        }
        guard transitionTask == nil else { return }
        if wantsOpen, NSEvent.pressedMouseButtons != 0 { return }
        let delay: Duration = wantsOpen ? .milliseconds(80) : .milliseconds(160)
        transitionTask = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled, let self else { return }
            self.transitionTask = nil
            guard self.wantsOpen != self.model.isOpen else { return }
            if self.wantsOpen {
                self.model.open()
            } else {
                self.model.close()
            }
            self.updatePointer()
        }
    }
}
