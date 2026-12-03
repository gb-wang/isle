// Ported from bkemo under GPLv3; upstream Blinko credit retained.
import AppKit
import ApplicationServices
import BtdKit
import os

/// Records the frontmost app, its focused window title and document (titles need
/// Accessibility), and in browsers the site's host, as spans on disk, all day.
/// With websites on it also keeps the whole page address, and with titles on the
/// focused control's role and name (never its contents). Optional signals add the page
/// path, the open Obsidian note or document and the git repo (Settings › Screen time). After the idle threshold the window is kept as an
/// idle span, which only project attribution reads.
@MainActor
final class FocusTracker {
    static let sampleInterval: TimeInterval = 2
    /// How often the open span is written, so readers see time up to now.
    static let checkpointInterval: TimeInterval = 15
    /// The lock screen and screen saver count as away, not as an app.
    static let ignored: Set<String> = ["com.apple.loginwindow", "com.apple.ScreenSaver.Engine", "com.apple.screensaver"]

    private let logger = Logger(subsystem: "me.gbwang.btd.recorder", category: "focus")
    private let store: ActivityStore
    private let sites = BrowserSites()
    private var sampleTask: Task<Void, Never>?
    private var sampleGeneration = 0
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    private(set) var automationDenied: [String] = []
    private var timer: Timer?
    private var lastCheckpoint = Date.distantPast
    /// Asleep or locked: nothing is recorded until it wakes or unlocks.
    private var asleep = false

    private var spanner = ActivitySpanner(sampleInterval: FocusTracker.sampleInterval)
    var current: ActivitySpan? { spanner.current }
    private(set) var idle = false
    /// No input for this long counts as away; the span ends at the last input.
    private var idleThreshold: TimeInterval = 5 * 60
    private var recordTitles = false
    private var recordWebsites = false
    private var signals = RecorderSignalOptions()
    /// Apps the account chose not to record: their time counts as away.
    private var excluded: Set<String> = []
    /// Paused from the Screen Time page; persisted by the caller.
    var paused = false {
        didSet { if paused { invalidateSample(); close(at: .now) } }
    }

    var accessibility: Bool { AXIsProcessTrusted() }
    var recording: Bool { !paused && !asleep && !idle }

    func refreshBrowserPermissions() {
        invalidateSample()
        automationDenied = []
        Task { await sites.refreshPermissions() }
    }

    init(store: ActivityStore) {
        self.store = store
    }

    /// Applies the account's recording settings (Settings → Screen time).
    func configure(_ settings: TrackerSettings) {
        invalidateSample()
        idleThreshold = settings.idleThreshold
        recordTitles = settings.recordTitles ?? false
        recordWebsites = settings.recordWebsites ?? false
        signals = RecorderSignalOptions(settings)
        excluded = Set(settings.excludedApps ?? [])
        // Whatever is open was recorded under the old rules; start afresh.
        if let span = current, excluded.contains(span.bundleID) || (!recordTitles && span.title != nil) || (!recordWebsites && span.domain != nil)
            || (!signals.pagePaths && span.page != nil) || (!signals.gitRepos && span.repo != nil) || (!recordTitles && span.path != nil)
            || (!signals.fullURLs && span.url != nil) || (!signals.focusedElement && span.element != nil) {
            close(at: .now)
        }
    }

    /// `BTD_TRACKER_HEADLESS=1` (automated checks): no permission prompts, no Apple Events.
    static let headless = ProcessInfo.processInfo.environment["BTD_TRACKER_HEADLESS"] == "1"

    func start() {
        guard timer == nil else { return }
        let options = ["AXTrustedCheckOptionPrompt": !Self.headless] as CFDictionary  // kAXTrustedCheckOptionPrompt
        if recordTitles && !AXIsProcessTrustedWithOptions(options) {
            logger.notice("Accessibility not granted; window titles unavailable")
        }

        func observe(_ center: NotificationCenter, _ name: Notification.Name, _ action: @escaping @MainActor (FocusTracker) -> Void) {
            let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { if let self { action(self) } }
            }
            observers.append((center, token))
        }
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification, NSWorkspace.sessionDidResignActiveNotification] {
            observe(workspace, name) { $0.sleep() }
        }
        for name in [NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification, NSWorkspace.sessionDidBecomeActiveNotification] {
            observe(workspace, name) { $0.asleep = false }
        }
        let distributed = DistributedNotificationCenter.default()
        observe(distributed, .init("com.apple.screenIsLocked")) { $0.sleep() }
        observe(distributed, .init("com.apple.screenIsUnlocked")) { $0.asleep = false }
        observe(workspace, NSWorkspace.didActivateApplicationNotification) { $0.sample() }
        observe(NotificationCenter.default, NSApplication.willTerminateNotification) { $0.close(at: .now) }

        timer = Timer.scheduledTimer(withTimeInterval: Self.sampleInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.sample() }
        }
        sample()
    }

    func stop() {
        timer?.invalidate(); timer = nil; invalidateSample()
        for (center, token) in observers { center.removeObserver(token) }
        observers.removeAll()
        close(at: .now)
    }

    private func invalidateSample() {
        sampleGeneration += 1
        sampleTask?.cancel(); sampleTask = nil
    }
    private func sleep() {
        invalidateSample()
        close(at: .now)
        asleep = true
    }

    private func sample() {
        let now = Date.now
        let idleFor = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
        idle = idleFor >= idleThreshold
        guard !paused, !asleep,
              let app = NSWorkspace.shared.frontmostApplication, let bundleID = app.bundleIdentifier,
              !Self.ignored.contains(bundleID), !excluded.contains(bundleID)
        else {
            // Away: the span ended when input stopped.
            close(at: now.addingTimeInterval(-min(idleFor, idleThreshold)))
            return
        }
        if idle {
            // Idle, not away: the window it was left on continues as an idle span.
            invalidateSample()
            guard current?.bundleID == bundleID else { close(at: now.addingTimeInterval(-idleFor)); return }
            let wasIdle = current?.isIdle == true
            save(spanner.idle(since: now.addingTimeInterval(-idleFor), now: now))
            if !wasIdle || now.timeIntervalSince(lastCheckpoint) >= Self.checkpointInterval { checkpoint() }
            return
        }
        guard sampleTask == nil else { return }
        let appName = app.localizedName ?? bundleID, pid = app.processIdentifier
        let titles = recordTitles, websites = !Self.headless && recordWebsites, signals = Self.headless ? RecorderSignalOptions() : signals
        let generation = sampleGeneration
        sampleTask = Task { [weak self, sites] in
            let snapshot = await sites.inspect(pid: pid, bundleID: bundleID, appName: appName, titles: titles, websites: websites, signals: signals)
            guard let self else { return }
            defer { if generation == self.sampleGeneration { self.sampleTask = nil } }
            guard generation == self.sampleGeneration, !Task.isCancelled, !self.paused, !self.asleep, !self.idle,
                  self.timer != nil, NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else { return }
            self.automationDenied = snapshot.denied
            self.record(ActivitySpan(start: now, end: .now, bundleID: bundleID, appName: appName, title: snapshot.title, path: snapshot.path,
                                     domain: snapshot.domain, page: snapshot.page, repo: snapshot.repo, url: snapshot.url, element: snapshot.element))
        }
    }

    private func record(_ next: ActivitySpan) {
        let previous = current
        save(spanner.record(next))
        if previous == nil || current?.start != previous?.start || next.end.timeIntervalSince(lastCheckpoint) >= Self.checkpointInterval { checkpoint() }
    }

    private func close(at end: Date) {
        guard current != nil else { return }
        save(spanner.close(at: end))
        do { try store.setCurrent(nil) } catch {
            logger.error("Couldn't save span: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func save(_ finished: ActivitySpan?) {
        guard let finished else { return }
        do { try store.append(finished) } catch {
            logger.error("Couldn't save span: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func checkpoint() {
        lastCheckpoint = .now
        try? store.setCurrent(current)
    }

    /// What Accessibility says about the front window: its title, its document (a file path,
    /// or in browsers such as Safari the page address) and, when asked, the focused control.
    nonisolated fileprivate static func focusedWindow(pid: pid_t, element wanted: Bool = false, webArea: Bool = false) -> (title: String?, path: String?, url: String?, element: String?) {
        let appElement = AXUIElementCreateApplication(pid)
        // A busy or launching app can hold an AX call for seconds (6 s by default), freezing
        // the sampler and the socket replies with it. A title can wait for the next sample.
        AXUIElementSetMessagingTimeout(appElement, 0.15)
        var window: CFTypeRef?
        guard AXUIElementCopyAttributeValue(appElement, kAXFocusedWindowAttribute as CFString, &window) == .success,
              let window, CFGetTypeID(window) == AXUIElementGetTypeID()
        else { return (nil, nil, nil, wanted ? focusedElement(appElement).name : nil) }
        let element = window as! AXUIElement
        AXUIElementSetMessagingTimeout(element, 0.15)
        var title: CFTypeRef?
        var document: CFTypeRef?
        AXUIElementCopyAttributeValue(element, kAXTitleAttribute as CFString, &title)
        AXUIElementCopyAttributeValue(element, kAXDocumentAttribute as CFString, &document)
        let path = (document as? String).flatMap { URL(string: $0) }.flatMap { $0.isFileURL ? $0.path(percentEncoded: false) : nil }
        var url = (document as? String).flatMap { $0.lowercased().hasPrefix("http") ? $0 : nil }
        let focused = wanted || (webArea && url == nil) ? focusedElement(appElement) : (name: nil, element: nil)
        // Browsers that do not answer Apple Events still expose the page as a web area with an address.
        if webArea, url == nil { url = webAddress(from: focused.element, window: element) }
        return ((title as? String).flatMap { $0.isEmpty ? nil : $0 }, path, url, wanted ? focused.name : nil)
    }

    nonisolated private static func text(_ element: AXUIElement, _ attribute: String) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success, let text = value as? String, !text.isEmpty else { return nil }
        return text
    }

    /// The focused control's role and name. Its value is never read, so typed text,
    /// passwords included, cannot be recorded.
    nonisolated private static func focusedElement(_ app: AXUIElement) -> (name: String?, element: AXUIElement?) {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXFocusedUIElementAttribute as CFString, &value) == .success,
              let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return (nil, nil) }
        let element = value as! AXUIElement
        AXUIElementSetMessagingTimeout(element, 0.15)
        let role = text(element, kAXRoleDescriptionAttribute as String) ?? text(element, kAXRoleAttribute as String)
        let name = text(element, kAXTitleAttribute as String) ?? text(element, kAXDescriptionAttribute as String)
            ?? text(element, kAXPlaceholderValueAttribute as String) ?? text(element, kAXIdentifierAttribute as String)
        return (ScreenLocation.element(role: role, name: name), element)
    }

    /// The address of the web page in a window: the web area around the focused control,
    /// else the first one found in a bounded walk of the window.
    nonisolated private static func webAddress(from focused: AXUIElement?, window: AXUIElement) -> String? {
        func address(_ element: AXUIElement) -> String? {
            guard text(element, kAXRoleAttribute as String) == "AXWebArea" else { return nil }
            var value: CFTypeRef?
            guard AXUIElementCopyAttributeValue(element, "AXURL" as CFString, &value) == .success, let value else { return nil }
            return (value as? URL)?.absoluteString ?? (value as? String)
        }
        var cursor = focused
        for _ in 0..<40 {
            guard let element = cursor else { break }
            if let found = address(element) { return found }
            var parent: CFTypeRef?
            guard AXUIElementCopyAttributeValue(element, kAXParentAttribute as CFString, &parent) == .success,
                  let parent, CFGetTypeID(parent) == AXUIElementGetTypeID() else { break }
            cursor = (parent as! AXUIElement)
        }
        // Breadth first, at most 250 elements and 60 ms, so a large page cannot hold the sampler.
        var queue = [window], seen = 0
        let deadline = Date.now.addingTimeInterval(0.06)
        while !queue.isEmpty, seen < 250, Date.now < deadline {
            let element = queue.removeFirst(); seen += 1
            AXUIElementSetMessagingTimeout(element, 0.05)
            if let found = address(element) { return found }
            var children: CFTypeRef?
            if AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &children) == .success, let list = children as? [AXUIElement] {
                queue.append(contentsOf: list.prefix(40))
            }
        }
        return nil
    }
}

/// The site open in the front browser tab, by asking the browser over Apple Events on
/// every sample (a few milliseconds), so switching tabs is seen even when two pages share
/// a window title, or the browser titles every window with its own name, as Ardia does.
/// The host is always kept; the path and the whole address only when their switches are on.
/// The tab's title stands in for a window title that is empty or only the app's name.
actor BrowserSites {
    private static let safari = "tell application id \"%@\" to get {name, URL} of current tab of front window"
    private static let chromium = "tell application id \"%@\" to get {title, URL} of active tab of front window"
    private static let templates: [String: String] = [
        "com.apple.Safari": safari, "com.apple.SafariTechnologyPreview": safari,
        "com.google.Chrome": chromium, "com.google.Chrome.canary": chromium, "com.brave.Browser": chromium,
        "com.microsoft.edgemac": chromium, "company.thebrowser.Browser": chromium, "com.vivaldi.Vivaldi": chromium,
        "company.thebrowser.dia": chromium, "com.ardia.browser": chromium, "com.pauldavis.crest": chromium,
    ]
    /// A script's `with timeout` is not honoured when it runs on the concurrency pool: a busy
    /// browser held one for 32 to 97 s in testing. The recorder stops waiting after this long.
    static let deadline: TimeInterval = 2.5

    private let signals = RecorderSignals()
    private let runner = BrowserScripts()

    struct Snapshot { var title: String?; var path: String?; var domain: String?; var page: String?; var repo: String?; var url: String?; var element: String?; var denied: [String] }
    typealias Site = (host: String, page: String?, url: String?, title: String?)

    /// Browsers with no Apple Events dictionary for tabs; their page comes from Accessibility.
    private static let accessibilityBrowsers: Set<String> = ["org.mozilla.firefox", "org.mozilla.firefoxdeveloperedition", "org.mozilla.nightly",
        "app.zen-browser.zen", "org.mozilla.librewolf", "net.waterfox.waterfox", "com.kagi.kagimacOS", "com.duckduckgo.macos.browser"]

    func inspect(pid: pid_t, bundleID: String, appName: String, titles: Bool, websites: Bool, signals options: RecorderSignalOptions) async -> Snapshot {
        let browser = Self.templates[bundleID] != nil || Self.accessibilityBrowsers.contains(bundleID)
        // The web area is only looked for where Apple Events cannot answer, or were refused.
        let viaAccessibility = websites && titles && browser && (Self.templates[bundleID] == nil || deniedIDs.contains(bundleID))
        let window = titles ? FocusTracker.focusedWindow(pid: pid, element: options.focusedElement, webArea: viaAccessibility) : (title: nil, path: nil, url: nil, element: nil)
        var site = websites ? await self.site(bundleID: bundleID, appName: appName) : nil
        if websites, site == nil, browser, let address = window.url, let host = Self.host(from: address) {
            site = (host: host, page: ScreenLocation.page(fromURL: address), url: ScreenLocation.address(address), title: nil)
        }
        var title = window.title
        if titles, let tab = site?.title, title == nil || title == appName { title = tab }
        // File paths, notes and repos read window titles and documents, so they need titles on.
        let found = titles ? signals.resolve(bundleID: bundleID, pid: pid, title: title, path: window.path, options: options) : .init(path: nil, repo: nil)
        return Snapshot(title: title, path: found.path, domain: site?.host, page: options.pagePaths ? site?.page : nil, repo: found.repo,
                        url: options.fullURLs ? site?.url : nil, element: window.element, denied: denied.sorted())
    }

    /// The last answer from each browser, used while it is too slow to answer.
    private var last: [String: Site] = [:]
    private var deniedIDs: Set<String> = []
    /// Browser names that refused Automation.
    private(set) var denied: Set<String> = []

    /// A grant may have changed while the owner was in System Settings.
    /// Retry on the next sample, only if website recording is enabled.
    func refreshPermissions() {
        deniedIDs.removeAll()
        denied.removeAll()
        last.removeAll()
    }

    /// The front tab's host, its host and path for page rules, its whole address and its title.
    func site(bundleID: String, appName: String) async -> Site? {
        guard let template = Self.templates[bundleID], !deniedIDs.contains(bundleID) else { return nil }
        switch await runner.run(String(format: template, bundleID), key: bundleID, deadline: Self.deadline) {
        case .late:
            // Still waiting on an earlier question: keep the page it last reported.
            return last[bundleID]
        case .failed(-1743):
            // The user said no in Privacy & Security → Automation; stop asking.
            deniedIDs.insert(bundleID)
            denied.insert(appName)
            return nil
        case .failed:
            last[bundleID] = nil
            return nil
        case .answer(let title, let url):
            let site = url.flatMap(Self.host(from:)).map {
                (host: $0, page: url.flatMap(ScreenLocation.page(fromURL:)), url: url.flatMap(ScreenLocation.address), title: title?.isEmpty == false ? title : nil)
            }
            last[bundleID] = site
            return site
        }
    }

    nonisolated static func host(from url: String) -> String? {
        // Local HTML files have no host; record them under one the web app classifies.
        if url.lowercased().hasPrefix("file:") { return "file.localhost" }
        guard let parsed = URL(string: url), let scheme = parsed.scheme?.lowercased(), ["http", "https"].contains(scheme),
              var host = parsed.host()?.lowercased()
        else { return nil }
        if host.hasPrefix("www.") { host.removeFirst(4) }
        return host.isEmpty ? nil : host
    }
}

/// Runs browser scripts on a serial queue per browser, never on the concurrency pool, and
/// stops waiting at a deadline. A browser whose question is still out is not asked again
/// until it answers, so a hung browser holds one thread, not the sampler or other browsers.
nonisolated final class BrowserScripts: @unchecked Sendable {
    enum Outcome: Sendable { case answer(title: String?, url: String?), failed(Int), late }

    private let lock = NSLock()
    private var waiting: Set<String> = []
    /// One queue and compiled script per browser; a script is touched only on its queue.
    private var lanes: [String: (queue: DispatchQueue, script: Box)] = [:]
    nonisolated private final class Box: @unchecked Sendable { var source = ""; var script: NSAppleScript? }

    func run(_ source: String, key: String, deadline: TimeInterval) async -> Outcome {
        guard let lane = lock.withLock({ () -> (queue: DispatchQueue, script: Box)? in
            guard waiting.insert(key).inserted else { return nil }
            if let lane = lanes[key] { return lane }
            let lane = (queue: DispatchQueue(label: "me.gbwang.btd.recorder.browser.\(key)", qos: .utility), script: Box())
            lanes[key] = lane
            return lane
        }) else { return .late }
        return await withCheckedContinuation { continuation in
            let once = Once(continuation)
            lane.queue.async { [self] in
                if lane.script.source != source { lane.script.source = source; lane.script.script = NSAppleScript(source: source) }
                let script = lane.script.script
                var error: NSDictionary?
                let result = script?.executeAndReturnError(&error)
                lock.withLock { _ = waiting.remove(key) }
                if let code = error?[NSAppleScript.errorNumber] as? Int { once.resume(.failed(code)); return }
                // {title, URL}: a list of two; a lone text is taken as the address.
                if let result, result.numberOfItems >= 2 {
                    once.resume(.answer(title: result.atIndex(1)?.stringValue, url: result.atIndex(2)?.stringValue))
                } else {
                    once.resume(.answer(title: nil, url: result?.stringValue))
                }
            }
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + deadline) { once.resume(.late) }
        }
    }

    nonisolated private final class Once: @unchecked Sendable {
        private var continuation: CheckedContinuation<Outcome, Never>?
        private let lock = NSLock()
        init(_ continuation: CheckedContinuation<Outcome, Never>) { self.continuation = continuation }
        func resume(_ outcome: Outcome) {
            let pending = lock.withLock { () -> CheckedContinuation<Outcome, Never>? in defer { continuation = nil }; return continuation }
            pending?.resume(returning: outcome)
        }
    }
}
