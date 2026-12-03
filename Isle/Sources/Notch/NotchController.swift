import AppKit
import SwiftUI

/// Places the notch panel on the notched screen and opens or closes the notch
/// as the pointer comes and goes.
final class NotchController {
    /// Big enough for the open notch and its shadow.
    static let canvasSize = CGSize(width: 760, height: 320)

    private let model: NotchModel
    private let panel: NotchPanel
    private var screen: NSScreen?
    private var monitors: [Any] = []
    private var observers: [NSObjectProtocol] = []
    private var transitionTask: Task<Void, Never>?
    private var isPointerInside = false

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
        let frame = screen.frame
        panel.setFrame(CGRect(
            x: frame.midX - Self.canvasSize.width / 2,
            y: frame.maxY - Self.canvasSize.height,
            width: Self.canvasSize.width,
            height: Self.canvasSize.height
        ), display: true)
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
        let inside = interactiveRect(on: screen).contains(NSEvent.mouseLocation)
        if panel.ignoresMouseEvents == inside {
            panel.ignoresMouseEvents = !inside
        }
        isPointerInside = inside
        reconcile()
    }

    private var wantsOpen: Bool {
        if model.isPinnedOpen { return true }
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
