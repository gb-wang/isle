import AppKit
import AVFoundation
import Observation
import os

nonisolated private let log = Logger(subsystem: "com.gbwang.isle", category: "camera")

/// The camera for the Mirror tab. It runs only while the mirror shows: the tab starts
/// it when it appears and stops it when it goes, so the camera light is never on
/// behind a closed notch.
@Observable
final class CameraMirror {
    enum State: Equatable {
        case idle, starting, running
        /// Camera access refused in System Settings › Privacy & Security.
        case denied
        case noCamera
        /// The camera kept failing to start; the mirror offers to try again.
        case failed
    }

    private(set) var state = State.idle

    @ObservationIgnored let capture = CaptureBox()
    /// Made with the session, so it's attached before the session first starts: a session
    /// started with nothing to send frames to sometimes can't connect the camera once
    /// a layer arrives (CoreMediaIO's -67520), and stays dark.
    @ObservationIgnored let preview: AVCaptureVideoPreviewLayer
    @ObservationIgnored private var users = 0
    @ObservationIgnored private var retries = 0
    @ObservationIgnored private var errorObserver: NSObjectProtocol?

    static let maxRetries = 3

    init() {
        preview = AVCaptureVideoPreviewLayer(session: capture.session)
        preview.videoGravity = .resizeAspectFill
        errorObserver = NotificationCenter.default.addObserver(
            forName: AVCaptureSession.runtimeErrorNotification, object: capture.session, queue: .main
        ) { [weak self] notification in
            let error = notification.userInfo?[AVCaptureSessionErrorKey] as? NSError
            MainActor.assumeIsolated { self?.recover(from: error) }
        }
    }

    func start() {
        users += 1
        guard users == 1 else { return }
        retries = 0
        let status = AVCaptureDevice.authorizationStatus(for: .video)
        log.info("Mirror opened; camera access \(status.rawValue, privacy: .public)")
        switch status {
        case .authorized:
            run()
        case .notDetermined:
            state = .starting
            Task { [weak self] in
                let granted = await AVCaptureDevice.requestAccess(for: .video)
                guard let self, self.users > 0 else { return }
                if granted { self.run() } else { self.state = .denied }
            }
        default:
            state = .denied
        }
    }

    func stop() {
        users = max(0, users - 1)
        guard users == 0 else { return }
        state = .idle
        capture.stop()
    }

    func retry() {
        guard users > 0 else { return }
        retries = 0
        state = .starting
        capture.restart { [weak self] found in self?.started(found) }
    }

    func openPrivacySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera") {
            NSWorkspace.shared.open(url)
        }
    }

    private func run() {
        state = .starting
        capture.start { [weak self] found in self?.started(found) }
    }

    private nonisolated func started(_ found: Bool) {
        Task { @MainActor in
            guard self.users > 0, self.state == .starting else { return }
            log.info("Camera \(found ? "running" : "not found", privacy: .public)")
            self.state = found ? .running : .noCamera
        }
    }

    /// CoreMediaIO sometimes fails to connect the camera as the session starts. A new
    /// input and a fresh start almost always bring it back.
    private func recover(from error: NSError?) {
        log.error("Camera error: \(error?.localizedDescription ?? "unknown", privacy: .public) (\(error?.code ?? 0, privacy: .public))")
        guard users > 0 else { return }
        guard retries < Self.maxRetries else {
            state = .failed
            capture.stop()
            return
        }
        retries += 1
        state = .starting
        let delay = 0.3 * Double(retries)
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard let self, self.users > 0, self.state == .starting else { return }
            self.capture.restart { [weak self] found in self?.started(found) }
        }
    }
}

/// The capture session, used only on its own queue: starting it blocks for a moment.
nonisolated final class CaptureBox: @unchecked Sendable {
    let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "com.gbwang.isle.camera")
    private var input: AVCaptureDeviceInput?

    func start(_ done: @escaping @Sendable (Bool) -> Void) {
        queue.async { [self] in
            guard configure() else { return done(false) }
            if !session.isRunning { session.startRunning() }
            log.info("Session running: \(self.session.isRunning, privacy: .public)")
            done(true)
        }
    }

    /// Stops, swaps in a new input for the camera, and starts again.
    func restart(_ done: @escaping @Sendable (Bool) -> Void) {
        queue.async { [self] in
            if session.isRunning { session.stopRunning() }
            if let input {
                session.beginConfiguration()
                session.removeInput(input)
                session.commitConfiguration()
                self.input = nil
            }
            guard configure() else { return done(false) }
            session.startRunning()
            log.info("Session restarted, running: \(self.session.isRunning, privacy: .public)")
            done(true)
        }
    }

    func stop() {
        queue.async { [self] in
            if session.isRunning { session.stopRunning() }
        }
    }

    private func configure() -> Bool {
        if input != nil { return true }
        // The built-in camera sits in the notch; others (Continuity, USB) only without one.
        let device = AVCaptureDevice.DiscoverySession(
            deviceTypes: [.builtInWideAngleCamera], mediaType: .video, position: .unspecified
        ).devices.first ?? AVCaptureDevice.default(for: .video)
        log.info("Camera device: \(device?.localizedName ?? "none", privacy: .public)")
        guard let device, let input = try? AVCaptureDeviceInput(device: device) else { return false }
        session.beginConfiguration()
        if session.canSetSessionPreset(.high) { session.sessionPreset = .high }
        guard session.canAddInput(input) else {
            session.commitConfiguration()
            return false
        }
        session.addInput(input)
        session.commitConfiguration()
        self.input = input
        return true
    }
}
