import AppKit
import BtdKit
import Observation
import Security
import ServiceManagement
import os

/// Records screen time and activity for btd and uploads it, in place of btd Recorder.
///
/// The recording is btd's own `FocusTracker` and `ScreenTimeModel`, copied into
/// Vendor/btd. Everything it keeps is Isle's: the connection (preferences and the
/// Keychain), the recordings (Application Support/<bundle id>/btd) and the device id and
/// settings (the `<bundle id>.screen-time` preferences). So btd, btd Recorder and the btd
/// checkout can all be deleted and Isle goes on recording and uploading. Once, when Isle
/// first records for an account btd Recorder recorded for, it moves on btd Recorder's
/// device id, settings and recordings, so btd keeps seeing one Mac.
///
/// It needs Accessibility (window titles) and, for websites, Automation for each
/// browser. It takes no screenshots, so it never needs Screen Recording.
@Observable
final class ScreenTimeRecorder {
    static let productionServer = "https://btd.gbwang.me"
    /// btd Recorder, retired by this.
    nonisolated static let recorderBundleID = "btd.gbwang.me"
    static let recorderPath = "/Applications/btd Recorder.app"

    private(set) var session: BtdSession?
    private(set) var accountName: String?
    /// Recording now: connected, and btd Recorder isn't running.
    private(set) var screen: ScreenTimeModel?
    private(set) var settingsSyncedAt: Date?
    private(set) var isRecorderRunning = false
    private(set) var isRecorderInstalled = false
    private(set) var isBusy = false
    var error: String?

    @ObservationIgnored private let defaults = UserDefaults.standard
    /// Recordings, one folder per account.
    @ObservationIgnored private let directory: URL
    /// The device id, whether to record and the settings, as ScreenTimeModel keeps them.
    @ObservationIgnored private let store: UserDefaults
    @ObservationIgnored private var api: BtdAPIClient?
    @ObservationIgnored private var syncTask: Task<Void, Never>?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private let log = Logger(subsystem: "com.gbwang.isle", category: "screen-time")

    /// Where btd Recorder kept its recordings and preferences, read once to move them on.
    private static let recorderDirectory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("me.gbwang.btd")
    private static let recorderStore = "me.gbwang.btd.recorder"

    init() {
        let id = Bundle.main.bundleIdentifier ?? "com.gbwang.isle"
        directory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(id).appendingPathComponent("btd")
        store = UserDefaults(suiteName: "\(id).screen-time") ?? .standard
        let saved = defaults.data(forKey: "btd.session").flatMap { try? BtdJSON.decoder().decode(BtdSession.self, from: $0) }
        session = saved
        accountName = defaults.string(forKey: "btd.accountName")
        api = saved.flatMap { session in IsleKeychain.token(for: session).map { BtdAPIClient(configuration: session, token: $0) } }
    }

    var isConnected: Bool { api != nil }

    /// The connection btd Recorder made, which Isle can take over.
    var recorderConnection: (session: BtdSession, name: String?)? {
        let recorder = UserDefaults(suiteName: Self.recorderBundleID)
        guard let data = recorder?.data(forKey: "session"),
              let session = try? BtdJSON.decoder().decode(BtdSession.self, from: data) else { return nil }
        return (session, recorder?.string(forKey: "accountName.\(session.key)"))
    }

    func start() {
        guard observers.isEmpty else { return }
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                guard app?.bundleIdentifier == Self.recorderBundleID else { return }
                MainActor.assumeIsolated { self?.update() }
            })
        }
        update()
        syncTask = Task { [weak self] in
            while !Task.isCancelled {
                await self?.syncSettings()
                try? await Task.sleep(for: .seconds(60))
            }
        }
    }

    func stop() {
        screen?.stop()
        screen = nil
    }

    /// Doesn't record while btd Recorder records for the same btd: the same time would
    /// count twice, and its recordings can't move on while it still writes them.
    private func update() {
        isRecorderRunning = !NSRunningApplication.runningApplications(withBundleIdentifier: Self.recorderBundleID).isEmpty
        isRecorderInstalled = FileManager.default.fileExists(atPath: Self.recorderPath)
        let recorderServer = recorderConnection?.session.server
        let competing = isRecorderRunning && (recorderServer == nil || recorderServer == session?.server)
        guard !competing, let session, let api else {
            stop()
            return
        }
        guard screen == nil else { return }
        adoptRecorderData(for: session)
        let screen = ScreenTimeModel(
            directory: directory.appendingPathComponent(session.key), api: api, demo: false, preferencesOverride: store
        )
        screen.start()
        self.screen = screen
        log.notice("Recording screen time for btd")
        Task { await syncSettings() }
    }

    /// Reads what to record from btd (Settings › Projects & time › Mac recorder).
    /// Offline, the last settings stay in force.
    func syncSettings() async {
        guard let api, let screen else { return }
        do {
            let server = try await api.recorderSettings()
            screen.settings = server.applied(to: screen.settings)
            if let recording = server.recording { screen.enabled = recording }
            screen.configure()
            settingsSyncedAt = .now
            error = nil
        } catch BtdError.unauthorized {
            error = "btd no longer accepts this token. Connect again with a new recorder token."
        } catch is CancellationError {
        } catch {
            self.error = error.localizedDescription
        }
    }

    // MARK: Connecting

    /// Connects with a recorder token made on the web.
    func connect(server: String, token: String) async {
        isBusy = true
        defer { isBusy = false }
        do {
            let url = try ServerAddress.normalize(server)
            let bearer = token.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !bearer.isEmpty else { throw BtdError.unauthorized }
            let identity = try await BtdAPIClient(configuration: try BtdSession(server: url, account: "verifying"), token: bearer).account()
            let session = try BtdSession(server: url, account: String(identity.id))
            let client = BtdAPIClient(configuration: session, token: bearer)
            // Refuse a token that can't read the recorder settings now, rather than fail every minute later.
            _ = try await client.recorderSettings()
            try save(session: session, token: bearer, name: identity.name, client: client)
        } catch BtdError.forbidden {
            error = "That token can't read the recorder settings. Make a recorder token in btd › Settings › Projects & time."
        } catch {
            self.error = error.localizedDescription
        }
    }

    /// Takes over from btd Recorder: copies its connection, quits it, moves it to the
    /// Trash and has Isle open at login instead. Its recordings stay where they are.
    func takeOverFromRecorder() async {
        #if DEBUG
        // A development build has its own settings and comes and goes; the installed Isle takes over.
        error = "Replace btd Recorder from the installed \(Self.installedName), not from a development build."
        return
        #else
        guard let connection = recorderConnection else {
            error = "btd Recorder isn't connected to btd. Connect Isle with a recorder token instead."
            return
        }
        isBusy = true
        defer { isBusy = false }

        // macOS asks once whether Isle may use btd Recorder's token.
        guard let token = await IsleKeychain.recorderToken(for: connection.session) else {
            error = "Isle couldn't read btd Recorder's token. Choose Always Allow when macOS asks, or connect with a new recorder token."
            return
        }
        let client = BtdAPIClient(configuration: connection.session, token: token)
        do {
            _ = try await client.recorderSettings()
        } catch {
            self.error = "btd didn't accept btd Recorder's token: \(error.localizedDescription)"
            return
        }

        // Let btd Recorder close its open span before Isle writes the same files.
        await quitRecorder()
        guard !isRecorderRunning else {
            error = "btd Recorder didn't quit. Quit it from Activity Monitor and try again."
            return
        }
        do {
            try save(session: connection.session, token: token, name: connection.name, client: client)
        } catch {
            self.error = error.localizedDescription
            return
        }
        await moveRecorderToTrash()
        #endif
    }

    static let installedName = "Isle"
    static var canTakeOver: Bool {
        #if DEBUG
        false
        #else
        true
        #endif
    }

    /// Once per account: if btd Recorder recorded for this account (its folder is named by
    /// the same server and account), take its device id, settings, recording choice and
    /// recordings, so btd keeps seeing one Mac and nothing waiting to upload is lost.
    private func adoptRecorderData(for session: BtdSession) {
        let marker = "adopted.\(session.key)"
        guard !store.bool(forKey: marker) else { return }
        defer { store.set(true, forKey: marker) }
        let files = FileManager.default
        let source = Self.recorderDirectory.appendingPathComponent(session.key)
        let target = directory.appendingPathComponent(session.key)
        if files.fileExists(atPath: source.path), let recorder = UserDefaults(suiteName: Self.recorderStore) {
            for key in ["deviceId", "enabled", "settings"] where store.object(forKey: key) == nil {
                if let value = recorder.object(forKey: key) { store.set(value, forKey: key) }
            }
            do {
                try files.createDirectory(at: target, withIntermediateDirectories: true)
                for item in ["ScreenTime", "screen-uploads.json"] {
                    let from = source.appendingPathComponent(item), to = target.appendingPathComponent(item)
                    if files.fileExists(atPath: from.path), !files.fileExists(atPath: to.path) {
                        try files.copyItem(at: from, to: to)
                    }
                }
                log.notice("Moved on btd Recorder's device id, settings and recordings")
            } catch {
                log.error("Couldn't copy btd Recorder's recordings: \(error.localizedDescription, privacy: .public)")
            }
        }
        // Connecting Isle is asking it to record; the web's switch can still pause it.
        if store.object(forKey: "enabled") == nil { store.set(true, forKey: "enabled") }
    }

    func disconnect() {
        if let session { IsleKeychain.remove(for: session) }
        defaults.removeObject(forKey: "btd.session")
        defaults.removeObject(forKey: "btd.accountName")
        stop()
        session = nil
        api = nil
        accountName = nil
        settingsSyncedAt = nil
        error = nil
    }

    func quitRecorder() async {
        for app in NSRunningApplication.runningApplications(withBundleIdentifier: Self.recorderBundleID) {
            app.terminate()
        }
        for _ in 0..<40 {
            if NSRunningApplication.runningApplications(withBundleIdentifier: Self.recorderBundleID).isEmpty { break }
            try? await Task.sleep(for: .seconds(0.25))
        }
        update()
    }

    private func save(session: BtdSession, token: String, name: String?, client: BtdAPIClient) throws {
        try IsleKeychain.save(token, for: session)
        defaults.set(try BtdJSON.encoder().encode(session), forKey: "btd.session")
        defaults.set(name, forKey: "btd.accountName")
        stop()
        self.session = session
        api = client
        accountName = name
        error = nil
        update()
        // Recording has to start with the Mac, whatever else is installed.
        #if !DEBUG
        if SMAppService.mainApp.status != .enabled {
            try? SMAppService.mainApp.register()
        }
        #endif
    }

    /// Into the Trash, so it can be put back, and out of Launch Services, so the btd
    /// shell can't start it by bundle id.
    private func moveRecorderToTrash() async {
        let url = URL(fileURLWithPath: Self.recorderPath)
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        let trashed: URL? = await withCheckedContinuation { continuation in
            NSWorkspace.shared.recycle([url]) { moved, failure in
                if let failure { Logger(subsystem: "com.gbwang.isle", category: "screen-time").error("Couldn't move btd Recorder to the Trash: \(failure.localizedDescription, privacy: .public)") }
                continuation.resume(returning: moved[url])
            }
        }
        if let trashed {
            let lsregister = "/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
            for path in [url.path, trashed.path] {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: lsregister)
                process.arguments = ["-u", path]
                try? process.run()
            }
        }
        update()
    }
}

/// Isle's own Keychain items for its btd tokens, and a one-time read of btd Recorder's.
nonisolated enum IsleKeychain {
    /// The recorder token screen time uploads with, and the token the calendar reads with.
    enum Item: String, Sendable {
        case screenTime = "com.gbwang.isle.btd"
        case calendar = "com.gbwang.isle.btd.calendar"
    }
    /// Where btd Recorder (BtdKit's TokenKeychain) keeps its token.
    private static let recorderService = "me.gbwang.btd"

    private static func query(_ service: String, _ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account]
    }

    static func save(_ token: String, for session: BtdSession, item: Item = .screenTime) throws {
        let base = query(item.rawValue, session.key)
        let values: [String: Any] = [
            kSecValueData as String: Data(token.utf8),
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]
        var status = SecItemUpdate(base as CFDictionary, values as CFDictionary)
        if status == errSecItemNotFound {
            status = SecItemAdd(base.merging(values) { _, new in new } as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw BtdError.rejected("Keychain couldn't save the token (\(status)).") }
    }

    /// Without asking: a read at launch must never wait on a dialog.
    static func token(for session: BtdSession, item: Item = .screenTime) -> String? {
        var q = query(item.rawValue, session.key)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        q[kSecUseAuthenticationUI as String] = kSecUseAuthenticationUISkip
        var value: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &value) == errSecSuccess, let data = value as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func remove(for session: BtdSession, item: Item = .screenTime) {
        SecItemDelete(query(item.rawValue, session.key) as CFDictionary)
    }

    /// btd Recorder's token. The item trusts only btd Recorder, so macOS asks the
    /// user; the read waits for that answer off the main thread.
    @concurrent nonisolated static func recorderToken(for session: BtdSession) async -> String? {
        var q: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: recorderService,
            kSecAttrAccount as String: session.key,
        ]
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var value: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &value)
        guard status == errSecSuccess, let data = value as? Data else {
            Logger(subsystem: "com.gbwang.isle", category: "screen-time").error("Couldn't read btd Recorder's token: \(status)")
            return nil
        }
        return String(data: data, encoding: .utf8)
    }
}
