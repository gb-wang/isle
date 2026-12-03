import AppKit
import Darwin
import Observation
import UniformTypeIdentifiers
import os

/// One download, as Ardia's `downloads.list` reports it.
struct ArdiaDownload: Identifiable, Equatable, Decodable {
    let id: String
    var filename: String
    var path: String?
    var state: String
    var paused: Bool
    var received: Double
    var total: Double
    /// Bytes a second.
    var speed: Double

    var isActive: Bool { state == "downloading" }
    var isFinished: Bool { state == "finished" }
    var fraction: Double? { total > 0 ? min(1, received / total) : nil }

    /// Seconds left at the current speed.
    var remaining: Double? {
        guard isActive, !paused, speed > 0, total > received else { return nil }
        return (total - received) / speed
    }

    enum CodingKeys: String, CodingKey { case id, filename, path, state, paused, received, total, speed }

    init(id: String, filename: String, path: String? = nil, state: String, paused: Bool = false,
         received: Double, total: Double, speed: Double = 0) {
        self.id = id
        self.filename = filename
        self.path = path
        self.state = state
        self.paused = paused
        self.received = received
        self.total = total
        self.speed = speed
    }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        path = try c.decodeIfPresent(String.self, forKey: .path)
        filename = try c.decodeIfPresent(String.self, forKey: .filename)
            ?? path.map { URL(fileURLWithPath: $0).lastPathComponent } ?? "Download"
        state = try c.decodeIfPresent(String.self, forKey: .state) ?? "downloading"
        paused = try c.decodeIfPresent(Bool.self, forKey: .paused) ?? false
        received = try c.decodeIfPresent(Double.self, forKey: .received) ?? 0
        total = try c.decodeIfPresent(Double.self, forKey: .total) ?? 0
        speed = try c.decodeIfPresent(Double.self, forKey: .speed) ?? 0
    }

    /// The icon Finder uses for this kind of file.
    var icon: NSImage {
        let type = UTType(filenameExtension: URL(fileURLWithPath: filename).pathExtension) ?? .data
        return NSWorkspace.shared.icon(for: type)
    }
}

/// Follows downloads in Ardia through its control socket while Ardia is running.
/// Ardia doesn't announce downloads, so this asks for the running ones every
/// two seconds, and every second while one is going.
@Observable
final class ArdiaDownloads {
    nonisolated static let bundleID = "com.ardia.browser"

    /// Running downloads, then the ones that finished in the last few minutes.
    private(set) var items: [ArdiaDownload] = []
    private(set) var isArdiaRunning = false
    /// Off, nothing is asked and nothing is shown.
    var isEnabled = true {
        didSet { if isEnabled != oldValue { ardiaChanged() } }
    }

    var active: [ArdiaDownload] { items.filter(\.isActive) }

    /// The progress of everything downloading, by bytes. Nil when sizes are unknown.
    var progress: Double? {
        let running = active
        let total = running.reduce(0) { $0 + $1.total }
        guard !running.isEmpty, total > 0, running.allSatisfy({ $0.total > 0 }) else { return nil }
        return min(1, running.reduce(0) { $0 + $1.received } / total)
    }

    @ObservationIgnored var onStart: (() -> Void)?
    @ObservationIgnored var onFinish: ((ArdiaDownload) -> Void)?

    @ObservationIgnored private let log = Logger(subsystem: "com.gbwang.isle", category: "downloads")
    @ObservationIgnored private var poller: Task<Void, Never>?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private var recent: [(item: ArdiaDownload, at: Date)] = []
    @ObservationIgnored private var requestID = 0
    #if DEBUG
    @ObservationIgnored private var isPreviewing = false
    #endif

    private static var socketPath: String {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/com.ardia.browser/ArdiaControl.sock").path
    }

    /// How long a finished download stays in the list.
    private static let keepFinished: TimeInterval = 5 * 60

    func start() {
        guard observers.isEmpty else { return }
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                guard app?.bundleIdentifier == Self.bundleID else { return }
                MainActor.assumeIsolated { self?.ardiaChanged() }
            })
        }
        ardiaChanged()
    }

    private func ardiaChanged() {
        isArdiaRunning = !NSRunningApplication.runningApplications(withBundleIdentifier: Self.bundleID).isEmpty
        if isArdiaRunning, isEnabled {
            guard poller == nil else { return }
            poller = Task { [weak self] in
                // Give a launching Ardia a moment to open its socket.
                try? await Task.sleep(for: .seconds(1))
                while !Task.isCancelled {
                    guard let self else { return }
                    await self.poll()
                    try? await Task.sleep(for: .seconds(self.active.isEmpty ? 2 : 1))
                }
            }
        } else {
            poller?.cancel()
            poller = nil
            #if DEBUG
            guard !isPreviewing else { return }
            #endif
            items = isEnabled ? items.filter { !$0.isActive } : []
        }
    }

    // MARK: Actions

    func pause(_ item: ArdiaDownload) { perform(item.paused ? "downloads.resume" : "downloads.pause", item) }
    func cancel(_ item: ArdiaDownload) { perform("downloads.cancel", item) }

    func open(_ item: ArdiaDownload) {
        if let path = item.path, FileManager.default.fileExists(atPath: path) {
            NSWorkspace.shared.open(URL(fileURLWithPath: path))
        } else {
            perform("downloads.open", item)
        }
    }

    func reveal(_ item: ArdiaDownload) {
        if let path = item.path, FileManager.default.fileExists(atPath: path) {
            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
        } else {
            perform("downloads.reveal", item)
        }
    }

    func dismiss(_ item: ArdiaDownload) {
        recent.removeAll { $0.item.id == item.id }
        items.removeAll { $0.id == item.id && !$0.isActive }
    }

    private func perform(_ method: String, _ item: ArdiaDownload) {
        Task {
            let _: Anything? = await call(method, ["id": item.id])
            await poll()
        }
    }

    // MARK: Polling

    private struct Page: Decodable { var items: [ArdiaDownload] }

    /// Accepts any result, for methods called only for what they do.
    private struct Anything: Decodable {
        init(from decoder: any Decoder) throws {}
    }

    private struct Reply<Value: Decodable>: Decodable {
        struct Failure: Decodable { var message: String? }
        var result: Value?
        var error: Failure?
    }

    private func poll() async {
        #if DEBUG
        guard !isPreviewing else { return }
        #endif
        guard let page: Page = await call("downloads.list", ["state": "downloading", "limit": 20]) else { return }
        let running = page.items
        let before = Set(active.map(\.id))
        let now = Set(running.map(\.id))

        // Ones that stopped running: find out how they ended.
        let ended = before.subtracting(now)
        if !ended.isEmpty, let latest: Page = await call("downloads.list", ["limit": 20]) {
            for item in latest.items where ended.contains(item.id) {
                recent.removeAll { $0.item.id == item.id }
                if item.isFinished {
                    recent.insert((item, .now), at: 0)
                    onFinish?(item)
                }
            }
        }
        recent.removeAll { Date().timeIntervalSince($0.at) > Self.keepFinished || now.contains($0.item.id) }

        let next = running + recent.map(\.item)
        if next != items { items = next }
        if !now.subtracting(before).isEmpty { onStart?() }
    }

    /// Sends one request to Ardia's control socket and decodes its result.
    private func call<Result: Decodable>(_ method: String, _ params: [String: any Sendable]) async -> Result? {
        requestID += 1
        let request: [String: Any] = ["id": requestID, "method": method, "params": params]
        guard let body = try? JSONSerialization.data(withJSONObject: request) else { return nil }
        guard let line = await Self.send(body, to: Self.socketPath) else { return nil }
        do {
            let reply = try JSONDecoder().decode(Reply<Result>.self, from: line)
            if let error = reply.error {
                log.error("Ardia refused \(method, privacy: .public): \(error.message ?? "", privacy: .public)")
            }
            return reply.result
        } catch {
            log.error("Unexpected reply to \(method, privacy: .public): \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    /// One line of JSON out, one line back, with a two-second limit each way.
    @concurrent nonisolated private static func send(_ body: Data, to path: String) async -> Data? {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        defer { close(fd) }

        var timeout = timeval(tv_sec: 2, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        var noSignal: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSignal, socklen_t(MemoryLayout<Int32>.size))

        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        guard bytes.count < MemoryLayout.size(ofValue: address.sun_path) else { return nil }
        withUnsafeMutableBytes(of: &address.sun_path) { buffer in
            buffer.copyBytes(from: bytes)
            buffer[bytes.count] = 0
        }
        let connected = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard connected == 0 else { return nil }

        var message = body
        message.append(0x0A)
        let sent = message.withUnsafeBytes { buffer -> Bool in
            var offset = 0
            while offset < buffer.count {
                let n = write(fd, buffer.baseAddress! + offset, buffer.count - offset)
                guard n > 0 else { return false }
                offset += n
            }
            return true
        }
        guard sent else { return nil }

        var reply = Data()
        var chunk = [UInt8](repeating: 0, count: 16384)
        while !reply.contains(0x0A) {
            let n = read(fd, &chunk, chunk.count)
            guard n > 0 else { break }
            reply.append(contentsOf: chunk[0..<n])
            guard reply.count < 4 << 20 else { return nil }
        }
        guard let end = reply.firstIndex(of: 0x0A) else { return reply.isEmpty ? nil : reply }
        return reply[..<end]
    }

    // MARK: Previews

    #if DEBUG
    /// Asks Ardia for its latest downloads and logs what came back.
    func probe() {
        Task {
            let page: Page? = await call("downloads.list", ["limit": 3])
            log.notice("probe: \(page.map { "\($0.items.count) items: " + $0.items.map { "\($0.filename) \($0.state) \(Int($0.received))/\(Int($0.total))" }.joined(separator: ", ") } ?? "no reply", privacy: .public)")
        }
    }

    func preview(_ stage: String) {
        isPreviewing = stage != "off"
        switch stage {
        case "start":
            items = [ArdiaDownload(id: "preview", filename: "IINA.v1.5.2.dmg", state: "downloading",
                                   received: 46_000_000, total: 112_444_318, speed: 6_400_000)]
            onStart?()
        case "done":
            let item = ArdiaDownload(id: "preview", filename: "IINA.v1.5.2.dmg", state: "finished",
                                     received: 112_444_318, total: 112_444_318)
            items = [item]
            onFinish?(item)
        default:
            items = []
        }
    }
    #endif
}
