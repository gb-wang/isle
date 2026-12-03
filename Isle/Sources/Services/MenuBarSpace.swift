import AppKit
import ApplicationServices
import Observation
import os

private let log = Logger(subsystem: "com.gbwang.isle", category: "menubar")

/// Where the front app's menu titles sit in the menu bar, so the closed
/// notch's wings can stay clear of them. Reads the menu bar through
/// Accessibility; without access it knows nothing and the wings keep their
/// full width.
@Observable
final class MenuBarSpace {
    /// Each menu title's left and right edge, in points from the left of its screen.
    private(set) var titleSpans: [ClosedRange<CGFloat>] = []

    /// Whether anything the menus affect is on screen. Polling for menus that
    /// change without the front app changing only runs then.
    @ObservationIgnored var isNeeded: () -> Bool = { false }
    @ObservationIgnored private var observer: NSObjectProtocol?
    @ObservationIgnored private var poll: Task<Void, Never>?
    @ObservationIgnored private var settle: Task<Void, Never>?
    @ObservationIgnored private var generation = 0

    #if DEBUG
    /// Pretends the front app's menus end here (islectl menus-*); nil reads them again.
    @ObservationIgnored var simulatedEnd: CGFloat? {
        didSet { refresh() }
    }
    #endif

    func start() {
        observer = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.frontAppChanged() }
        }
        poll = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2))
                guard let self else { return }
                if self.isNeeded() { self.refresh() }
            }
        }
        refresh()
    }

    /// Reads the new app's menus now, then again once it has had a moment to
    /// build them: some apps fill their menu bar after they activate.
    private func frontAppChanged() {
        refresh()
        settle?.cancel()
        settle = Task { [weak self] in
            for delay in [0.4, 1.2] {
                try? await Task.sleep(for: .seconds(delay))
                guard !Task.isCancelled else { return }
                self?.refresh()
            }
        }
    }

    func refresh() {
        guard AXIsProcessTrusted(), let app = NSWorkspace.shared.frontmostApplication else {
            apply([], generation: nil)
            return
        }
        generation += 1
        let current = generation
        let pid = app.processIdentifier
        let screens = NSScreen.screens.map(\.frame)
        // Accessibility calls wait on the other app, so keep them off the main thread.
        Task.detached(priority: .utility) { [weak self] in
            let spans = Self.readTitleSpans(pid: pid, screens: screens)
            await self?.apply(spans, generation: current)
        }
    }

    private func apply(_ spans: [ClosedRange<CGFloat>], generation reading: Int?) {
        if let reading, reading != generation { return }
        var spans = spans
        #if DEBUG
        if let simulatedEnd { spans = [0...simulatedEnd] }
        #endif
        guard spans != titleSpans else { return }
        titleSpans = spans
        log.debug("Front app menus end at \(spans.map(\.upperBound).max() ?? 0, privacy: .public)")
    }

    nonisolated private static func readTitleSpans(pid: pid_t, screens: [CGRect]) -> [ClosedRange<CGFloat>] {
        guard let primary = screens.first else { return [] }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.25)
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXMenuBarAttribute as CFString, &value) == .success,
              let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return [] }
        let menuBar = value as! AXUIElement
        AXUIElementSetMessagingTimeout(menuBar, 0.25)
        var children: CFTypeRef?
        guard AXUIElementCopyAttributeValue(menuBar, kAXChildrenAttribute as CFString, &children) == .success,
              let items = children as? [AXUIElement] else { return [] }

        return items.compactMap { item in
            guard let frame = frame(of: item), frame.width > 0, frame.height > 0 else { return nil }
            // Accessibility measures down from the top left of the primary screen.
            let center = CGPoint(x: frame.midX, y: primary.maxY - frame.midY)
            guard let screen = screens.first(where: { $0.contains(center) }) else { return nil }
            return (frame.minX - screen.minX)...(frame.maxX - screen.minX)
        }
    }

    nonisolated private static func frame(of element: AXUIElement) -> CGRect? {
        AXUIElementSetMessagingTimeout(element, 0.25)
        var values: CFArray?
        let attributes = [kAXPositionAttribute, kAXSizeAttribute] as CFArray
        guard AXUIElementCopyMultipleAttributeValues(element, attributes, [], &values) == .success,
              let list = values as? [AnyObject], list.count == 2,
              CFGetTypeID(list[0]) == AXValueGetTypeID(), CFGetTypeID(list[1]) == AXValueGetTypeID()
        else { return nil }
        var origin = CGPoint.zero
        var size = CGSize.zero
        guard AXValueGetValue(list[0] as! AXValue, .cgPoint, &origin),
              AXValueGetValue(list[1] as! AXValue, .cgSize, &size) else { return nil }
        return CGRect(origin: origin, size: size)
    }
}
