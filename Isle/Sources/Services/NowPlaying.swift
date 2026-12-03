import AppKit
import ImageIO
import Observation
import os
import SwiftUI

private let log = Logger(subsystem: "com.gbwang.isle", category: "media")

/// Any JSON value, keeping `null` apart from a missing key.
nonisolated enum JSONValue: Decodable, Equatable, Sendable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([JSONValue])
    case object([String: JSONValue])

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(Double.self) {
            self = .number(value)
        } else if let value = try? container.decode(String.self) {
            self = .string(value)
        } else if let value = try? container.decode([JSONValue].self) {
            self = .array(value)
        } else {
            self = .object(try container.decode([String: JSONValue].self))
        }
    }

    var string: String? { if case .string(let value) = self { value } else { nil } }
    var double: Double? { if case .number(let value) = self { value } else { nil } }
    var int: Int? { double.map { Int($0) } }
    var bool: Bool? { if case .bool(let value) = self { value } else { nil } }
}

/// One line of `mediaremote-adapter.pl stream` output.
private nonisolated struct AdapterMessage: Decodable, Sendable {
    let type: String
    let diff: Bool?
    let payload: [String: JSONValue]?
}

private nonisolated struct DecodedArtwork: Sendable {
    let data: Data
    let color: Color?
}

/// MediaRemote command IDs, as the adapter's `send` command takes them.
nonisolated enum MediaCommand: Int, Sendable {
    case play = 0, pause = 1, togglePlayPause = 2, nextTrack = 4, previousTrack = 5
    case advanceShuffleMode = 6, advanceRepeatMode = 7
}

struct NowPlayingInfo: Equatable {
    var title: String
    var artist: String
    var album: String
    /// The app playing it; for web players this is the browser, not its helper process.
    var bundleID: String
    var isPlaying: Bool
    var duration: TimeInterval
    /// Elapsed time as of `timestamp`.
    var elapsed: TimeInterval
    var timestamp: Date
    var rate: Double
    /// 1 off, 2 albums, 3 tracks.
    var shuffleMode: Int?
    /// 1 off, 2 one track, 3 all.
    var repeatMode: Int?
    /// Enabled command IDs. Empty when the player didn't say.
    var commands: Set<Int>

    var subtitle: String {
        [artist, album].filter { !$0.isEmpty }.joined(separator: " — ")
    }

    func supports(_ command: MediaCommand) -> Bool {
        commands.isEmpty || commands.contains(command.rawValue)
    }
}

/// What's playing on this Mac, from any app, with playback controls.
///
/// macOS 15.4 and later only let Apple-signed processes read MediaRemote, so
/// this runs the bundled mediaremote-adapter through /usr/bin/perl and reads
/// its JSON stream.
@Observable
final class NowPlaying {
    private(set) var info: NowPlayingInfo?
    private(set) var artwork: NSImage?
    private(set) var artworkColor: Color = .white
    private(set) var appIcon: NSImage?
    /// Whether the closed notch should show the player: while playing, and a
    /// while after pausing, as set in Preferences.
    private(set) var isLiveActive = false
    private(set) var isAdapterAvailable = true
    /// Whether the current track is one of the user's favorites in Music. Nil
    /// until known, and for other players: they don't offer favorites to other apps.
    private(set) var isFavorite: Bool?

    @ObservationIgnored private let prefs: Preferences
    @ObservationIgnored private var state: [String: JSONValue] = [:]
    @ObservationIgnored private var process: Process?
    @ObservationIgnored private var readTask: Task<Void, Never>?
    @ObservationIgnored private var lingerTask: Task<Void, Never>?
    @ObservationIgnored private var commandProcesses: [Process] = []
    @ObservationIgnored private var artworkSignature: Int?
    @ObservationIgnored private var artworkTrack: String?
    @ObservationIgnored private var failures: [Date] = []
    @ObservationIgnored private var isStopping = false

    init(prefs: Preferences) {
        self.prefs = prefs
    }

    private var adapter: (script: String, framework: String)? {
        guard let base = Bundle.main.resourceURL?.appendingPathComponent("MediaRemoteAdapter") else { return nil }
        let script = base.appendingPathComponent("mediaremote-adapter.pl").path
        let framework = base.appendingPathComponent("MediaRemoteAdapter.framework").path
        let files = FileManager.default
        guard files.fileExists(atPath: script), files.fileExists(atPath: framework) else { return nil }
        return (script, framework)
    }

    // MARK: Stream

    func start() {
        guard process == nil else { return }
        guard let adapter else {
            isAdapterAvailable = false
            return
        }
        isStopping = false
        Self.endOrphans(of: adapter.script)

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
        process.arguments = [adapter.script, adapter.framework, "stream", "--micros", "--debounce=60"]
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            isAdapterAvailable = false
            return
        }
        self.process = process

        let handle = output.fileHandleForReading
        readTask = Task { [weak self] in
            do {
                for try await line in handle.bytes.lines {
                    guard let message = await Self.decode(line) else { continue }
                    await self?.apply(message)
                }
            } catch {}
            self?.streamEnded()
        }
    }

    /// Ends adapters a copy of this app left running when it was killed rather than quit
    /// (they outlive it until the next song change). Only this bundle's, and only those
    /// whose parent is gone, so another copy of Isle keeps its own.
    private static var clearedOrphans = false
    private static func endOrphans(of script: String) {
        guard !clearedOrphans else { return }
        clearedOrphans = true
        let pkill = Process()
        pkill.executableURL = URL(fileURLWithPath: "/usr/bin/pkill")
        pkill.arguments = ["-P", "1", "-f", NSRegularExpression.escapedPattern(for: script)]
        pkill.standardOutput = FileHandle.nullDevice
        pkill.standardError = FileHandle.nullDevice
        try? pkill.run()
    }

    func stop() {
        isStopping = true
        process?.terminate()
        process = nil
        readTask?.cancel()
        readTask = nil
    }

    private func streamEnded() {
        process = nil
        readTask = nil
        guard !isStopping else { return }
        // Restart, unless the adapter keeps dying (a macOS update may have broken it).
        failures = failures.filter { $0.timeIntervalSinceNow > -60 } + [.now]
        guard failures.count < 4 else {
            log.error("mediaremote-adapter keeps exiting; giving up")
            isAdapterAvailable = false
            return
        }
        log.notice("mediaremote-adapter exited; restarting")
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            self?.start()
        }
    }

    @concurrent
    private nonisolated static func decode(_ line: String) async -> AdapterMessage? {
        try? JSONDecoder().decode(AdapterMessage.self, from: Data(line.utf8))
    }

    private func apply(_ message: AdapterMessage) async {
        guard message.type == "data", let payload = message.payload else { return }
        if message.diff == true {
            for (key, value) in payload {
                if value == .null {
                    state.removeValue(forKey: key)
                } else {
                    state[key] = value
                }
            }
        } else {
            state = payload
        }
        isAdapterAvailable = true
        await rebuild()
    }

    private func rebuild() async {
        guard let title = state["title"]?.string, let bundleID = state["bundleIdentifier"]?.string else {
            info = nil
            artwork = nil
            artworkSignature = nil
            artworkTrack = nil
            appIcon = nil
            updateLiveActivity()
            return
        }

        var commands = Set<Int>()
        var shuffleMode: Int?
        var repeatMode: Int?
        if case .array(let list)? = state["supportedCommands"] {
            for case .object(let command) in list {
                guard let id = command["id"]?.int else { continue }
                if command["enabled"]?.bool != false { commands.insert(id) }
                if case .object(let options)? = command["options"] {
                    if id == MediaCommand.advanceShuffleMode.rawValue {
                        shuffleMode = options["kMRMediaRemoteCommandInfoShuffleMode"]?.int
                    } else if id == MediaCommand.advanceRepeatMode.rawValue {
                        repeatMode = options["kMRMediaRemoteCommandInfoRepeatMode"]?.int
                    }
                }
            }
        }

        let appID = state["parentApplicationBundleIdentifier"]?.string ?? bundleID
        let newInfo = NowPlayingInfo(
            title: title,
            artist: state["artist"]?.string ?? "",
            album: state["album"]?.string ?? "",
            bundleID: appID,
            isPlaying: state["playing"]?.bool ?? false,
            duration: (state["durationMicros"]?.double ?? 0) / 1_000_000,
            elapsed: (state["elapsedTimeMicros"]?.double ?? 0) / 1_000_000,
            timestamp: state["timestampEpochMicros"]?.double.map { Date(timeIntervalSince1970: $0 / 1_000_000) } ?? .now,
            rate: state["playbackRate"]?.double ?? 1,
            shuffleMode: shuffleMode ?? state["shuffleMode"]?.int,
            repeatMode: repeatMode ?? state["repeatMode"]?.int,
            commands: commands
        )
        let old = info
        if old?.title != newInfo.title || old?.artist != newInfo.artist || old?.bundleID != appID {
            isFavorite = nil
        }
        if old?.bundleID != appID {
            appIcon = Self.icon(forBundleID: appID)
        }
        if newInfo != old {
            info = newInfo
        }
        if old == nil || old?.isPlaying != newInfo.isPlaying {
            updateLiveActivity()
        }
        await updateArtwork(track: "\(title)\u{1F}\(newInfo.artist)")
    }

    private func updateArtwork(track: String) async {
        guard let base64 = state["artworkData"]?.string else {
            // Artwork often arrives after the title; drop the previous track's meanwhile.
            if artworkTrack != track {
                artwork = nil
                artworkSignature = nil
                artworkColor = .white
            }
            return
        }
        let signature = base64.hashValue
        guard signature != artworkSignature else { return }
        artworkSignature = signature
        artworkTrack = track
        guard let decoded = await Self.decodeArtwork(base64), artworkSignature == signature else { return }
        artwork = NSImage(data: decoded.data)
        artworkColor = decoded.color ?? .white
    }

    /// Decodes the artwork and finds a bright, saturated version of its average color.
    @concurrent
    private nonisolated static func decodeArtwork(_ base64: String) async -> DecodedArtwork? {
        guard let data = Data(base64Encoded: base64) else { return nil }
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceThumbnailMaxPixelSize: 32,
              ] as CFDictionary)
        else { return DecodedArtwork(data: data, color: nil) }

        var pixel = [UInt8](repeating: 0, count: 4)
        let drawn = pixel.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return false }
            context.interpolationQuality = .medium
            context.draw(thumbnail, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            return true
        }
        guard drawn else { return DecodedArtwork(data: data, color: nil) }

        let color = NSColor(
            srgbRed: CGFloat(pixel[0]) / 255, green: CGFloat(pixel[1]) / 255,
            blue: CGFloat(pixel[2]) / 255, alpha: 1
        )
        var hue: CGFloat = 0, saturation: CGFloat = 0, brightness: CGFloat = 0, alpha: CGFloat = 0
        color.getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: &alpha)
        let tint = saturation < 0.12
            ? Color(white: 0.92)
            : Color(hue: hue, saturation: min(1, max(saturation, 0.45)), brightness: max(brightness, 0.85))
        return DecodedArtwork(data: data, color: tint)
    }

    private static func icon(forBundleID bundleID: String) -> NSImage? {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return nil }
        return NSWorkspace.shared.icon(forFile: url.path)
    }

    // MARK: Live activity

    func preferencesChanged() {
        updateLiveActivity()
    }

    private func updateLiveActivity() {
        lingerTask?.cancel()
        lingerTask = nil
        guard let info else {
            isLiveActive = false
            return
        }
        if info.isPlaying || prefs.pausedLinger < 0 {
            isLiveActive = true
            return
        }
        guard isLiveActive, prefs.pausedLinger > 0 else {
            isLiveActive = false
            return
        }
        let linger = prefs.pausedLinger
        lingerTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(linger))
            guard !Task.isCancelled else { return }
            self?.isLiveActive = false
        }
    }

    // MARK: Playback

    func elapsed(at date: Date) -> TimeInterval {
        guard let info else { return 0 }
        var elapsed = info.elapsed
        if info.isPlaying {
            elapsed += date.timeIntervalSince(info.timestamp) * (info.rate > 0 ? info.rate : 1)
        }
        elapsed = max(0, elapsed)
        return info.duration > 0 ? min(elapsed, info.duration) : elapsed
    }

    func togglePlayPause() {
        send(.togglePlayPause)
        guard var info else { return }
        // Show the change right away; the stream confirms it a moment later.
        info.elapsed = elapsed(at: .now)
        info.timestamp = .now
        info.isPlaying.toggle()
        self.info = info
        updateLiveActivity()
    }

    func nextTrack() { send(.nextTrack) }
    func previousTrack() { send(.previousTrack) }

    func seek(to seconds: TimeInterval) {
        run(["seek", String(Int64(max(0, seconds) * 1_000_000))])
        guard var info else { return }
        info.elapsed = seconds
        info.timestamp = .now
        self.info = info
    }

    func toggleShuffle() {
        guard var info else { return }
        let next = (info.shuffleMode ?? 1) == 1 ? 3 : 1
        run(["shuffle", String(next)])
        info.shuffleMode = next
        self.info = info
    }

    /// Off, then all, then one track, like Music.
    func cycleRepeat() {
        guard var info else { return }
        let next = switch info.repeatMode ?? 1 {
        case 1: 3
        case 3: 2
        default: 1
        }
        run(["repeat", String(next)])
        info.repeatMode = next
        self.info = info
    }

    // MARK: Favorites

    private static let musicBundleID = "com.apple.Music"

    /// Music doesn't enable MediaRemote's like command, so favorites go through
    /// its scripting dictionary. macOS asks once for permission to control Music.
    var canFavorite: Bool { info?.bundleID == Self.musicBundleID }

    /// Identifies the track, to drop answers that arrive after it changed.
    var trackKey: String? { info.map { "\($0.bundleID)\u{1F}\($0.title)\u{1F}\($0.artist)" } }

    func refreshFavorite() async {
        guard canFavorite, let track = trackKey else {
            isFavorite = nil
            return
        }
        let answer = await Self.runAppleScript(Self.favoriteScript(setTo: nil))
        guard trackKey == track else { return }
        isFavorite = answer.flatMap { Bool($0) }
    }

    func toggleFavorite() {
        guard canFavorite, let track = trackKey else { return }
        let target = !(isFavorite ?? false)
        isFavorite = target
        Task {
            let answer = await Self.runAppleScript(Self.favoriteScript(setTo: target))
            guard trackKey == track else { return }
            if let confirmed = answer.flatMap({ Bool($0) }) {
                isFavorite = confirmed
            } else {
                log.error("Couldn't change the favorite in Music")
                isFavorite = !target
            }
        }
    }

    private static func favoriteScript(setTo value: Bool?) -> String {
        let change = value.map { "set favorited of current track to \($0)\n" } ?? ""
        return """
        if application "Music" is running then
            tell application "Music"
                if player state is not stopped then
                    \(change)return favorited of current track
                end if
            end tell
        end if
        return "unknown"
        """
    }

    /// Runs AppleScript in osascript, so a slow reply from the target app never blocks the main thread.
    private nonisolated static func runAppleScript(_ source: String) async -> String? {
        await withCheckedContinuation { continuation in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            process.arguments = ["-e", source]
            let output = Pipe()
            process.standardOutput = output
            process.standardError = FileHandle.nullDevice
            process.standardInput = FileHandle.nullDevice
            process.terminationHandler = { finished in
                let data = output.fileHandleForReading.readDataToEndOfFile()
                let text = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                continuation.resume(returning: finished.terminationStatus == 0 ? text : nil)
            }
            do {
                try process.run()
            } catch {
                continuation.resume(returning: nil)
            }
        }
    }

    func openPlayerApp() {
        guard let bundleID = info?.bundleID,
              let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
    }

    private func send(_ command: MediaCommand) {
        run(["send", String(command.rawValue)])
    }

    private func run(_ arguments: [String]) {
        guard let adapter else { return }
        commandProcesses.removeAll { !$0.isRunning }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
        process.arguments = [adapter.script, adapter.framework] + arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        do {
            try process.run()
            commandProcesses.append(process)
        } catch {}
    }
}
