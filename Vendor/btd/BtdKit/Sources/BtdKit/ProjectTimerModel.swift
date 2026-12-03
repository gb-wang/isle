import Foundation
import Observation

/// One account's native timer controller. Pass the account's cache directory, and replace this
/// instance when accounts change. Transport and cache scope cannot change under in-flight work.
/// Cached state is read-only offline; only an explicitly retried uncertain online request is retained.
@Observable @MainActor public final class ProjectTimerModel {
    public private(set) var active: ProjectTimerSession?
    public private(set) var sessions: [ProjectTimerSession] = []
    public private(set) var historySessions: [ProjectTimerSession] = []
    public private(set) var historyCursor: String?
    public private(set) var historyLoaded = false
    public private(set) var historyLoading = false
    public var hasMoreHistory: Bool { !historyLoaded || historyCursor != nil }
    /// The poll stays bounded; loaded history extends the view, with fresh recent records winning.
    public var allSessions: [ProjectTimerSession] { merge(historySessions, sessions) }
    public private(set) var online = false
    public private(set) var busy = false
    public var error: String?
    public private(set) var completionSession: ProjectTimerSession?
    public private(set) var recoverySession: ProjectTimerSession?
    /// A session the server stopped because its task became Done or deleted elsewhere. Recorded time is kept.
    public private(set) var taskChangedSession: ProjectTimerSession?
    public private(set) var pendingMutation: ProjectTimerMutation?
    public private(set) var serverOffset: TimeInterval = 0
    public private(set) var heartbeatSeconds: TimeInterval = 10
    public private(set) var leaseSeconds: TimeInterval = 35
    public let deviceId: String
    public let directory: URL
    public var onTasksChanged: (@MainActor () async -> Void)?
    public var hasPendingMutation: Bool { pendingMutation != nil }
    /// The owner is back from sleep or lock; resume an away pause shortly before this limit.
    public private(set) var returningFromAway = false
    public var awayResumeLimit: TimeInterval = 30 * 60

    @ObservationIgnored private let transport: (any ProjectTimerTransport)?
    @ObservationIgnored private let now: @MainActor () -> Date
    @ObservationIgnored private let sleep: @Sendable (TimeInterval) async throws -> Void
    @ObservationIgnored private let file: URL
    @ObservationIgnored private let scope: String?
    @ObservationIgnored private var state: ProjectTimerState?
    @ObservationIgnored private var ownedSessionId: String?
    @ObservationIgnored private var suspended = false
    @ObservationIgnored private var requestInFlight = false
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var stateVersion = 0
    @ObservationIgnored private var historyVersion = 0
    @ObservationIgnored private var runner: Task<Void, Never>?
    @ObservationIgnored private var returnedAt: Date?

    private struct Cache: Codable {
        var scope: String?
        var deviceId: String
        var state: ProjectTimerState?
        var serverOffset: TimeInterval?
        var pending: ProjectTimerMutation?
        var completion: ProjectTimerSession?
        var recovery: ProjectTimerSession?
        var taskChanged: ProjectTimerSession?
        var error: String?
        var historySessions: [ProjectTimerSession]?
        var historyCursor: String?
        var historyLoaded: Bool?
    }

    public convenience init(directory: URL, api: BtdAPIClient? = nil, deviceId: String? = nil) {
        self.init(directory: directory, transport: api, deviceId: deviceId)
    }

    /// Injectable transport/clock/sleeper for deterministic tests. `scope` further isolates accounts
    /// sharing a directory. A restarted model never adopts an active cached or fetched session.
    public init(directory: URL, transport: (any ProjectTimerTransport)?, deviceId: String? = nil,
                scope: String? = nil, now: @escaping @MainActor () -> Date = { .now },
                sleep: @escaping @Sendable (TimeInterval) async throws -> Void = { try await Task.sleep(for: .seconds($0)) }) {
        self.directory = directory; self.transport = transport; self.scope = scope; self.now = now; self.sleep = sleep
        file = directory.appendingPathComponent("project-timer.json")
        let cached = (try? Data(contentsOf: file)).flatMap { try? BtdJSON.decoder().decode(Cache.self, from: $0) }
        let identityFile = directory.appendingPathComponent("project-timer-device-id")
        let savedId = (try? String(contentsOf: identityFile, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.deviceId = deviceId ?? savedId.flatMap { $0.isEmpty ? nil : $0 } ?? UUID().uuidString.lowercased()
        if let cached, cached.scope == scope, cached.deviceId == self.deviceId {
            state = cached.state; active = cached.state?.active; sessions = cached.state?.sessions ?? []
            historySessions = cached.historySessions ?? []
            historyCursor = cached.historyCursor; historyLoaded = cached.historyLoaded ?? false
            serverOffset = cached.serverOffset ?? 0
            error = cached.error
            pendingMutation = cached.pending; completionSession = cached.completion; recoverySession = cached.recovery
            taskChangedSession = cached.taskChanged
            if let active, active.deviceId == self.deviceId { recoverySession = active }
            heartbeatSeconds = cached.state?.heartbeatSeconds ?? 10; leaseSeconds = cached.state?.leaseSeconds ?? 35
        }
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try Data(self.deviceId.utf8).write(to: identityFile, options: .atomic)
        } catch { self.error = error.localizedDescription }
    }

    deinit { runner?.cancel() }

    /// Starts GET polling. Heartbeats are sent only for a session explicitly started/resumed/continued
    /// by this instance, and never for a restored session or after suspend/disconnection.
    public func startPolling() {
        guard runner == nil, transport != nil else { return }
        suspended = false
        let epoch = generation, sleep = sleep
        runner = Task { [weak self] in
            while !Task.isCancelled {
                guard self?.generation == epoch else { return }
                await self?.poll()
                let interval = min(5, max(1, (self?.heartbeatSeconds ?? 10) / 2))
                do { try await sleep(interval) } catch { return }
            }
        }
    }

    /// Explicit lifecycle boundary: cancels the runner and invalidates every in-flight reply.
    /// The lease will expire on the server; foregrounding requires recovery, not automatic adoption.
    public func suspend() {
        generation += 1; runner?.cancel(); runner = nil; suspended = true
        historyLoading = false
        online = false; busy = false; requestInFlight = false; ownedSessionId = nil
        if let active, active.deviceId == deviceId { recoverySession = active }
        saveCache()
    }

    public func refresh() async {
        guard !suspended, !requestInFlight, let transport else { return }
        requestInFlight = true
        let epoch = generation
        var holdsRequest = true
        defer { if holdsRequest, epoch == generation { requestInFlight = false } }
        do {
            let value = try await transport.timerState()
            guard epoch == generation, !Task.isCancelled else { return }
            let previous = recoverySession ?? (active?.deviceId == deviceId ? active : nil)
            apply(value); error = nil; saveCache()
            // Lookup is account-scoped and read-only. Release the timer request guard before
            // awaiting it, so another polling tick can still renew an explicitly owned lease.
            requestInFlight = false; holdsRequest = false
            if let previous, previous.deviceId == deviceId, value.active?.id != previous.id,
               !value.sessions.contains(where: { $0.id == previous.id }),
               !(value.affectedSessions ?? []).contains(where: { $0.id == previous.id }) {
                await resolveRecovery(previous, epoch: epoch, version: stateVersion)
            }
        } catch {
            guard epoch == generation else { return }
            disconnected(error)
        }
    }

    /// History has its own read lane: slow pages never hold the heartbeat/mutation guards.
    /// Successful mutations invalidate an older page rather than resurrecting edited/deleted rows.
    @discardableResult public func loadHistory(reset: Bool = false) async -> Bool {
        guard !suspended, !historyLoading, let transport else { return false }
        guard reset || !historyLoaded || historyCursor != nil else { return true }
        historyLoading = true
        let epoch = generation, version = historyVersion
        let cursor = reset || !historyLoaded ? nil : historyCursor
        defer { if epoch == generation { historyLoading = false } }
        do {
            let page = try await transport.timerHistory(cursor: cursor)
            guard epoch == generation, version == historyVersion, !Task.isCancelled else { return false }
            historySessions = merge(reset || !historyLoaded ? [] : historySessions, page.sessions)
            historyCursor = page.nextCursor; historyLoaded = true
            saveCache()
            return true
        } catch {
            guard epoch == generation else { return false }
            self.error = error.localizedDescription
            return false
        }
    }

    /// A single polling tick, also useful to hosts with their own scheduler. GET always sweeps stale
    /// leases before a possible heartbeat; a stopped session can never be locally revived.
    public func poll() async {
        let epoch = generation
        await refresh()
        if returningFromAway { await resumeAfterAway() }
        guard epoch == generation, !suspended, online, !requestInFlight, !busy, pendingMutation == nil,
              let active, active.deviceId == deviceId, ownedSessionId == active.id,
              now().addingTimeInterval(serverOffset).timeIntervalSince(active.lastHeartbeatAt) >= heartbeatSeconds else { return }
        _ = await heartbeat(sessionId: active.id, adopting: false)
    }

    public func elapsed(for session: ProjectTimerSession, at date: Date? = nil) -> TimeInterval {
        var at = (date ?? now()).addingTimeInterval(serverOffset)
        if session.status == .running,
           !online || suspended || (session.deviceId == deviceId && ownedSessionId != session.id)
            || at.timeIntervalSince(session.lastHeartbeatAt) >= leaseSeconds {
            at = min(at, session.lastHeartbeatAt)
        }
        return session.elapsed(at: at)
    }
    public func elapsed(at date: Date? = nil) -> TimeInterval { active.map { elapsed(for: $0, at: date) } ?? 0 }
    public func display(for session: ProjectTimerSession, at date: Date? = nil) -> String {
        ProjectTimerSession.display(seconds: elapsed(for: session, at: date))
    }
    public func display(at date: Date? = nil) -> String { ProjectTimerSession.display(seconds: elapsed(at: date)) }

    /// Starts a timer on a project, optionally for one Plane work item or with a note.
    /// The same project and item on the same local day continues that day's session.
    @discardableResult public func start(project: String, item: PlaneItem? = nil, note: String? = nil) async -> Bool {
        guard active == nil else { error = "Stop the current timer before starting another project."; return false }
        let tag = project.trimmingCharacters(in: .whitespacesAndNewlines)
        let text = (item?.title ?? note ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !tag.isEmpty, text.count <= 255, !text.contains(where: \.isNewline) else { error = "Choose a project; a note is one line."; return false }
        return await performAndNotify(.init(action: .start, deviceId: deviceId, project: tag, itemId: item?.id,
                                            title: text.isEmpty ? nil : text, timeZone: TimeZone.current.identifier))
    }

    @discardableResult public func pause() async -> Bool {
        guard let active, active.status == .running, active.deviceId == deviceId else {
            error = "Only this device can pause its running timer."; return false
        }
        return await perform(.init(action: .pause, deviceId: deviceId, sessionId: active.id))
    }

    /// Screen lock: pause this device's running session as away. Sleep needs no request,
    /// since the lapsed lease pauses at the last heartbeat.
    @discardableResult public func pauseForAway() async -> Bool {
        returningFromAway = false; returnedAt = nil
        guard let active, active.status == .running, active.deviceId == deviceId, ownedSessionId == active.id else { return false }
        return await perform(.init(action: .pause, deviceId: deviceId, sessionId: active.id, reason: "away"))
    }

    /// Wake or unlock. The next polls (at most a few seconds apart) resume an away pause younger
    /// than `awayResumeLimit`, retrying for two minutes while the network returns. Older pauses
    /// wait for the owner.
    public func returnFromAway() {
        returningFromAway = true; returnedAt = now()
    }
    /// A Resume or Stop link opened the app: that action replaces the automatic resume.
    public func cancelReturnFromAway() { returningFromAway = false; returnedAt = nil }

    private func resumeAfterAway() async {
        guard let returnedAt, now().timeIntervalSince(returnedAt) < 120 else { returningFromAway = false; return }
        // A link that opened the app arrives just after it becomes active; let it cancel first.
        guard now().timeIntervalSince(returnedAt) >= 1 else { return }
        // A pause sent just before sleep may be uncertain; its replay is idempotent.
        if let pendingMutation, pendingMutation.action == .pause, pendingMutation.reason == "away" {
            guard await retryPendingMutation() else { return }
        }
        guard online, !busy, !requestInFlight else { return }
        guard let active, active.deviceId == deviceId, active.status == .paused, active.pauseReason == .away,
              let pausedAt = active.pausedAt else { returningFromAway = false; return }
        returningFromAway = false
        guard now().addingTimeInterval(serverOffset).timeIntervalSince(pausedAt) <= awayResumeLimit else {
            recoverySession = active; saveCache(); return // Ask the owner instead.
        }
        if await resume() { recoverySession = nil; saveCache() }
    }
    @discardableResult public func resume() async -> Bool {
        guard let active, active.status == .paused, active.deviceId == deviceId else {
            error = "Only this device can resume its paused timer."; return false
        }
        return await perform(.init(action: .resume, deviceId: deviceId, sessionId: active.id))
    }
    @discardableResult public func stop() async -> Bool {
        guard let active else { error = "There is no active timer to stop."; return false }
        return await perform(.init(action: .stop, deviceId: deviceId, sessionId: active.id))
    }

    /// Changes a stopped session's times, and optionally moves it to another project.
    @discardableResult public func edit(session: ProjectTimerSession, project: String? = nil,
                                       segments: [ProjectTimerSegment]) async -> Bool {
        guard session.status == .stopped else { error = "Only stopped sessions can be edited."; return false }
        guard project.map({ !$0.trimmingCharacters(in: .whitespaces).isEmpty }) ?? true, valid(segments: segments) else {
            error = "Check the session's project and start/end times."; return false
        }
        return await perform(.init(action: .edit, sessionId: session.id, expectedRevision: session.revision,
                                   project: project, segments: segments))
    }
    @discardableResult public func split(session: ProjectTimerSession, at: Date) async -> Bool {
        guard session.status == .stopped, at > session.startedAt, let end = session.endedAt, at < end else {
            error = "Choose a split time within a stopped session."; return false
        }
        return await perform(.init(action: .split, sessionId: session.id, expectedRevision: session.revision, at: at))
    }
    /// Records finished work on a project, for example a period assigned to it from screen time.
    /// The server refuses any overlap with another session.
    @discardableResult public func log(project: String, item: PlaneItem? = nil, segments: [ProjectTimerSegment]) async -> Bool {
        guard !project.trimmingCharacters(in: .whitespaces).isEmpty, valid(segments: segments) else { error = "Check the project and times to record."; return false }
        return await perform(.init(action: .log, deviceId: deviceId, project: project, itemId: item?.id, title: item?.title, segments: segments))
    }
    @discardableResult public func delete(session: ProjectTimerSession) async -> Bool {
        guard session.status == .stopped else { error = "Only stopped sessions can be deleted."; return false }
        return await perform(.init(action: .delete, sessionId: session.id, expectedRevision: session.revision))
    }

    /// Explicit recovery choice. Fetch first so expired leases are swept, then continue only if the
    /// exact own-device session is still active. A disconnected stopped session must be corrected/started anew.
    @discardableResult public func continueRecovery() async -> Bool {
        guard let candidate = recoverySession, candidate.deviceId == deviceId else { return false }
        await refresh()
        guard online, let active, active.id == candidate.id, active.status != .stopped else {
            error = "This timer has ended. Correct its end time or start a new session."; return false
        }
        if active.status == .paused { return await resume() }
        guard pendingMutation == nil else { error = "Resolve the uncertain timer request first."; return false }
        return await heartbeat(sessionId: active.id, adopting: true)
    }
    public func clearCompletion() { completionSession = nil; saveCache() }
    public func clearTaskChanged() { taskChangedSession = nil; saveCache() }
    /// Dismisses an ended recovery correction. Live recoveries require an explicit continue or stop.
    public func clearRecovery() {
        guard recoverySession?.status == .stopped else { return }
        recoverySession = nil; saveCache()
    }

    /// Never runs automatically, including after reconnect or restart. New actions are blocked while
    /// this request's outcome is uncertain. Its operation ID and body survive restarts unchanged.
    @discardableResult public func retryPendingMutation() async -> Bool {
        guard let pendingMutation else { return false }
        return await performAndNotify(pendingMutation, retry: true)
    }

    private func performAndNotify(_ mutation: ProjectTimerMutation, retry: Bool = false) async -> Bool {
        let succeeded = await perform(mutation, retry: retry)
        // Task sync may await slow network work. Release the timer's request/busy guards first
        // so the polling runner can renew the lease while task refresh is still in progress.
        if succeeded, mutation.action == .start { await onTasksChanged?() }
        return succeeded
    }

    private func perform(_ mutation: ProjectTimerMutation, retry: Bool = false) async -> Bool {
        guard !suspended, online, let transport else { error = "Timer changes require a connection."; return false }
        guard !requestInFlight, !busy else { error = "Wait for the current timer request."; return false }
        guard pendingMutation == nil || (retry && pendingMutation == mutation) else {
            error = "Retry the uncertain timer request before making another change."; return false
        }
        let previousPending = pendingMutation
        pendingMutation = mutation
        do { try persist() } catch {
            pendingMutation = previousPending // Not sent: this must not become an offline queued mutation.
            self.error = "Could not preserve the timer request: " + error.localizedDescription; return false
        }
        busy = true; requestInFlight = true
        let epoch = generation
        defer { if epoch == generation { busy = false; requestInFlight = false } }
        do {
            let value = try await transport.timerMutation(mutation)
            guard epoch == generation, !Task.isCancelled else { return false }
            pendingMutation = nil
            historyVersion += 1
            // Only an acknowledged explicit start/resume grants this controller heartbeat ownership.
            if !retry, mutation.action == .start || mutation.action == .resume,
               let active = value.active, active.deviceId == deviceId {
                ownedSessionId = active.id; recoverySession = nil
            }
            apply(value)
            let affected = merge(value.sessions, value.affectedSessions ?? [])
            if retry, mutation.action == .start || mutation.action == .resume,
               let ended = (value.affectedSessions ?? []).first(where: {
                   $0.deviceId == deviceId && $0.status == .stopped && $0.stopReason == .disconnected
               }) {
                recoverySession = ended
            }
            if mutation.action == .stop, let stopped = affected.first(where: { $0.id == mutation.sessionId }),
               stopped.status == .stopped, stopped.stopReason == .manual {
                completionSession = stopped
                if recoverySession?.id == stopped.id { recoverySession = nil }
            }
            if let recoverySession, mutation.sessionId == recoverySession.id,
               mutation.action == .edit || mutation.action == .delete || mutation.action == .split {
                self.recoverySession = mutation.action == .delete ? nil : affected.first { $0.id == recoverySession.id }
            }
            if mutation.sessionId == taskChangedSession?.id, mutation.action != .stop { taskChangedSession = nil }
            if mutation.action == .delete {
                historySessions.removeAll { $0.id == mutation.sessionId }
                if completionSession?.id == mutation.sessionId { completionSession = nil }
            } else if let completionSession, let updated = affected.first(where: { $0.id == completionSession.id }) {
                self.completionSession = updated
            }
            error = nil; saveCache()
            return true
        } catch {
            guard epoch == generation else { return false }
            if isDefinitiveRejection(error) {
                pendingMutation = nil
                if let failure = error as? BtdError, failure == .unauthorized || failure == .forbidden {
                    disconnected(error)
                } else { self.error = error.localizedDescription; saveCache() }
            } else { disconnected(error) }
            return false
        }
    }

    private func heartbeat(sessionId: String, adopting: Bool) async -> Bool {
        guard !suspended, online, !requestInFlight, let transport else { return false }
        requestInFlight = true
        let epoch = generation
        defer { if epoch == generation { requestInFlight = false } }
        do {
            let value = try await transport.timerHeartbeat(sessionId: sessionId, deviceId: deviceId)
            guard epoch == generation, !Task.isCancelled else { return false }
            if adopting, value.active?.id == sessionId, value.active?.deviceId == deviceId {
                ownedSessionId = sessionId; recoverySession = nil
            }
            apply(value); error = nil; saveCache()
            return value.active?.id == sessionId
        } catch {
            guard epoch == generation else { return false }
            disconnected(error); return false
        }
    }

    private func apply(_ value: ProjectTimerState) {
        let previous = recoverySession ?? (active?.deviceId == deviceId ? active : nil)
        let wasActive = active
        stateVersion += 1
        var bounded = value
        bounded.sessions = Array(value.sessions.prefix(200))
        state = bounded; active = value.active; sessions = bounded.sessions
        let affected = merge(sessions, value.affectedSessions ?? [])
        // Keep already loaded rows fresh even when a recent record later falls out of the poll.
        let cachedIds = Set(historySessions.map(\.id))
        historySessions = merge(historySessions, affected.filter { historyLoaded || cachedIds.contains($0.id) })
        serverOffset = value.serverNow.timeIntervalSince(now())
        heartbeatSeconds = max(1, value.heartbeatSeconds); leaseSeconds = max(heartbeatSeconds, value.leaseSeconds)
        online = true
        if let active, active.deviceId == deviceId, ownedSessionId != active.id { recoverySession = active }
        else if let previous, let ended = affected.first(where: { $0.id == previous.id && $0.status == .stopped }),
                previous.id == recoverySession?.id || ended.stopReason == .disconnected {
            recoverySession = ended
        }
        // A Done/deleted task ends its session at server observation; that is not a disconnect to correct.
        if let wasActive, active?.id != wasActive.id,
           let ended = affected.first(where: { $0.id == wasActive.id && $0.status == .stopped && $0.stopReason == .taskChanged }) {
            taskChangedSession = ended
            if recoverySession?.id == ended.id { recoverySession = nil }
        }
        if ownedSessionId != active?.id { ownedSessionId = nil }
    }
    private func resolveRecovery(_ previous: ProjectTimerSession, epoch: Int, version: Int) async {
        guard let transport else { return }
        do {
            let session = try await transport.timerSession(id: previous.id)
            guard epoch == generation, version == stateVersion, !Task.isCancelled,
                  session.id == previous.id, session.deviceId == deviceId else { return }
            // A lookup never grants heartbeat ownership, even if the record is still live.
            if recoverySession?.id == previous.id || session.stopReason == .disconnected {
                recoverySession = session
            }
            if historyLoaded || historySessions.contains(where: { $0.id == session.id }) {
                historySessions = merge(historySessions, [session])
            }
            saveCache()
        } catch {
            guard epoch == generation, version == stateVersion else { return }
            if let failure = error as? BtdError, failure == .server(404) {
                if recoverySession?.id == previous.id { recoverySession = nil }
                historySessions.removeAll { $0.id == previous.id }
            } else { self.error = error.localizedDescription }
            saveCache()
        }
    }

    /// Stable newest-first ordering, deduplicating by id with the second source winning.
    private func merge(_ older: [ProjectTimerSession], _ newer: [ProjectTimerSession]) -> [ProjectTimerSession] {
        var records: [String: ProjectTimerSession] = [:]
        for session in older { records[session.id] = session }
        for session in newer { records[session.id] = session }
        return records.values.sorted {
            $0.startedAt == $1.startedAt ? $0.id > $1.id : $0.startedAt > $1.startedAt
        }
    }

    private func disconnected(_ failure: any Error) {
        online = false; ownedSessionId = nil; error = failure.localizedDescription
        if let active, active.deviceId == deviceId { recoverySession = active }
        saveCache()
    }
    private func valid(segments: [ProjectTimerSegment]) -> Bool {
        guard !segments.isEmpty else { return false }
        var end = Date.distantPast
        for segment in segments {
            guard let next = segment.end, segment.start >= end, next > segment.start else { return false }
            end = next
        }
        return true
    }
    private func isDefinitiveRejection(_ error: any Error) -> Bool {
        guard let error = error as? BtdError else { return false }
        switch error {
        case .unauthorized, .forbidden: return true
        case .server(let status): return (400..<500).contains(status) && ![408, 425, 429].contains(status)
        default: return false
        }
    }
    private func persist() throws {
        let cache = Cache(scope: scope, deviceId: deviceId, state: state, serverOffset: serverOffset, pending: pendingMutation,
                          completion: completionSession, recovery: recoverySession, taskChanged: taskChangedSession, error: error,
                          historySessions: historySessions, historyCursor: historyCursor, historyLoaded: historyLoaded)
        try BtdJSON.encoder().encode(cache).write(to: file, options: .atomic)
    }
    private func saveCache() {
        do { try persist() } catch { self.error = "Timer cache: " + error.localizedDescription }
    }
}
