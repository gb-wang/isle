import Foundation
import Testing
@testable import BtdKit

@MainActor private final class TimerTestClock {
    var date = Date(timeIntervalSince1970: 1_800_000_000)
    func advance(_ seconds: TimeInterval) { date.addTimeInterval(seconds) }
}

/// Synthetic authoritative server: sweeps leases, deduplicates operation IDs, and can lose replies
/// AFTER applying writes. No network, production data, real sleeps, or task store is involved.
@MainActor private final class TimerTestTransport: ProjectTimerTransport {
    let clock: TimerTestClock
    var offset: TimeInterval = 0
    var state: ProjectTimerState
    var reads = 0
    var heartbeats: [(String, String)] = []
    var mutations: [ProjectTimerMutation] = []
    var applied = Set<String>()
    var affectedIds: [String: [String]] = [:]
    var historyReads: [String?] = []
    var sessionReads: [String] = []
    var holdHistory = false
    var heldHistory: CheckedContinuation<ProjectTimerHistoryPage, any Error>?
    var holdSession = false
    var heldSession: CheckedContinuation<ProjectTimerSession, any Error>?
    var readFailure: (any Error)?
    var heartbeatFailure: (any Error)?
    var mutationRejection: (any Error)?
    var loseMutationReply = false
    var heldRead: CheckedContinuation<ProjectTimerState, any Error>?
    var heldMutation: CheckedContinuation<ProjectTimerState, any Error>?
    var holdMutation = false
    var holdRead = false
    /// Current servers pause a lapsed lease as away; older ones stopped it as disconnected.
    var pausesOnExpiry = false
    var time: Date { clock.date.addingTimeInterval(offset) }
    init(clock: TimerTestClock) { self.clock = clock; state = .init(serverNow: clock.date) }
    func timerState() async throws -> ProjectTimerState {
        reads += 1
        if holdRead { return try await withCheckedThrowingContinuation { heldRead = $0 } }
        if let readFailure { throw readFailure }
        sweep(); return snapshot()
    }
    func timerMutation(_ mutation: ProjectTimerMutation) async throws -> ProjectTimerState {
        mutations.append(mutation)
        if let mutationRejection { throw mutationRejection }
        sweep()
        if !applied.contains(mutation.operationId) {
            let previous = state.sessions
            switch mutation.action {
            case .start:
                guard state.active == nil else { throw BtdError.server(409) }
                let session = ProjectTimerSession(id: UUID().uuidString, project: mutation.project, itemId: mutation.itemId,
                    title: mutation.title ?? "", deviceId: mutation.deviceId!,
                    startedAt: time, lastHeartbeatAt: time, segments: [.init(start: time)], revision: 1)
                state.active = session; state.sessions.insert(session, at: 0)
            case .pause:
                update { session in
                    session.status = .paused; session.lastHeartbeatAt = time
                    session.pauseReason = mutation.reason == "away" ? .away : .manual
                    session.segments[session.segments.count - 1].end = time
                }
            case .resume:
                update { session in
                    session.status = .running; session.lastHeartbeatAt = time; session.pauseReason = nil
                    session.segments.append(.init(start: time))
                }
            case .stop: end(at: time, reason: .manual)
            case .edit:
                guard let index = state.sessions.firstIndex(where: { $0.id == mutation.sessionId }),
                      state.sessions[index].revision == mutation.expectedRevision else { throw BtdError.server(409) }
                state.sessions[index].segments = mutation.segments!
                state.sessions[index].startedAt = mutation.segments!.first!.start
                state.sessions[index].endedAt = mutation.segments!.last!.end
                if let project = mutation.project { state.sessions[index].project = project }
                state.sessions[index].revision += 1
            case .split:
                guard let index = state.sessions.firstIndex(where: { $0.id == mutation.sessionId }),
                      state.sessions[index].revision == mutation.expectedRevision else { throw BtdError.server(409) }
                let original = state.sessions[index], at = mutation.at!
                var left = original, right = original
                left.segments = original.segments.compactMap { segment in
                    guard segment.start < at else { return nil }
                    return .init(start: segment.start, end: min(segment.end!, at))
                }
                right.segments = original.segments.compactMap { segment in
                    guard segment.end! > at else { return nil }
                    return .init(start: max(segment.start, at), end: segment.end)
                }
                left.endedAt = left.segments.last!.end; left.revision += 1
                right.id = UUID().uuidString; right.startedAt = right.segments.first!.start; right.revision = 1
                state.sessions[index] = left; state.sessions.append(right)
            case .delete: state.sessions.removeAll { $0.id == mutation.sessionId }
            case .log:
                let segments = mutation.segments!
                for other in state.sessions {
                    for a in segments { for b in other.segments where a.start < (b.end ?? time) && b.start < a.end! { throw BtdError.server(409) } }
                }
                state.sessions.insert(ProjectTimerSession(id: UUID().uuidString, project: mutation.project, itemId: mutation.itemId, title: mutation.title ?? "", deviceId: mutation.deviceId!,
                    startedAt: segments[0].start, endedAt: segments.last!.end, status: .stopped, lastHeartbeatAt: segments.last!.end!, stopReason: .manual,
                    segments: segments, revision: 1), at: 0)
            }
            affectedIds[mutation.operationId] = state.sessions.filter { session in
                previous.first(where: { $0.id == session.id }) != session
            }.map(\.id)
            applied.insert(mutation.operationId)
        }
        if loseMutationReply { loseMutationReply = false; throw URLError(.networkConnectionLost) }
        if holdMutation { return try await withCheckedThrowingContinuation { heldMutation = $0 } }
        var reply = snapshot()
        reply.affectedSessions = state.sessions.filter { affectedIds[mutation.operationId, default: []].contains($0.id) }
        return reply
    }
    func timerHistory(cursor: String?) async throws -> ProjectTimerHistoryPage {
        historyReads.append(cursor)
        if holdHistory { return try await withCheckedThrowingContinuation { heldHistory = $0 } }
        let offset = Int(cursor?.replacingOccurrences(of: "opaque:", with: "") ?? "0")!
        let sorted = sortedSessions()
        return .init(sessions: Array(sorted.dropFirst(offset).prefix(200)),
                     nextCursor: sorted.count > offset + 200 ? "opaque:\(offset + 200)" : nil)
    }
    func timerSession(id: String) async throws -> ProjectTimerSession {
        sessionReads.append(id)
        if holdSession { return try await withCheckedThrowingContinuation { heldSession = $0 } }
        guard let session = state.sessions.first(where: { $0.id == id }) else { throw BtdError.server(404) }
        return session
    }
    func timerHeartbeat(sessionId: String, deviceId: String) async throws -> ProjectTimerState {
        heartbeats.append((sessionId, deviceId))
        if let heartbeatFailure { throw heartbeatFailure }
        sweep()
        if state.active?.id == sessionId, state.active?.deviceId == deviceId {
            update { $0.lastHeartbeatAt = time }
        }
        return snapshot()
    }
    func sortedSessions() -> [ProjectTimerSession] {
        state.sessions.sorted { $0.startedAt == $1.startedAt ? $0.id > $1.id : $0.startedAt > $1.startedAt }
    }
    func snapshot() -> ProjectTimerState {
        state.serverNow = time
        var reply = state
        reply.sessions = Array(sortedSessions().prefix(200))
        return reply
    }
    func addHistory(_ count: Int, after date: Date? = nil) {
        for index in 0..<count {
            let start = (date ?? time).addingTimeInterval(Double(index + 1) * 100)
            state.sessions.append(.init(id: UUID().uuidString, project: "work",
                title: "Historical \(index)", deviceId: "peer", startedAt: start,
                endedAt: start.addingTimeInterval(20), status: .stopped,
                lastHeartbeatAt: start.addingTimeInterval(20), stopReason: .manual,
                segments: [.init(start: start, end: start.addingTimeInterval(20))], revision: 1))
        }
    }
    func sweep() {
        guard let active = state.active, active.status == .running || !pausesOnExpiry,
              time.timeIntervalSince(active.lastHeartbeatAt) >= 35 else { return }
        if pausesOnExpiry {
            update { session in
                session.status = .paused; session.pauseReason = .away
                session.segments[session.segments.count - 1].end = session.lastHeartbeatAt
            }
        } else { end(at: active.lastHeartbeatAt, reason: .disconnected) }
    }
    func update(_ change: (inout ProjectTimerSession) -> Void) {
        guard var active = state.active else { return }
        change(&active); active.revision += 1; state.active = active
        if let index = state.sessions.firstIndex(where: { $0.id == active.id }) { state.sessions[index] = active }
    }
    func end(at date: Date, reason: ProjectTimerSession.StopReason) {
        update { session in
            session.status = .stopped; session.endedAt = date; session.stopReason = reason
            if session.segments.last?.end == nil { session.segments[session.segments.count - 1].end = date }
        }
        state.active = nil
    }
}

@MainActor private struct TimerFixture {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let clock = TimerTestClock()
    let server: TimerTestTransport
    let model: ProjectTimerModel
    init(device: String = "device-a") {
        server = TimerTestTransport(clock: clock)
        let clock = clock
        model = ProjectTimerModel(directory: folder, transport: server, deviceId: device, now: { clock.date })
    }
    func remove() { try? FileManager.default.removeItem(at: folder) }
}

@Suite @MainActor struct ProjectTimerTests {
    @Test func startNamesAProjectAndOptionallyAWorkItemOrNote() async throws {
        let f = TimerFixture(); defer { f.remove() }
        var changed = 0
        f.model.onTasksChanged = { changed += 1 }
        await f.model.refresh()
        let item = PlaneItem(id: UUID().uuidString.lowercased(), projectId: UUID().uuidString.lowercased(), identifier: "SYN-4", title: "Synthetic chapter")
        #expect(await f.model.start(project: " Thesis ", item: item, note: "ignored when an item is named"))
        let request = try #require(f.server.mutations.last)
        #expect(request.project == "Thesis" && request.itemId == item.id && request.title == "Synthetic chapter")
        let body = try request.body()
        #expect(body["project"] == .string("Thesis") && body["itemId"] == .string(item.id) && body["title"] == .string("Synthetic chapter"))
        // Nothing of the retired task timer is sent.
        #expect(body["taskId"] == nil && body["createTask"] == nil && body["reopenDone"] == nil && body["action"] == nil)
        #expect(changed == 1)
        #expect(f.model.active?.status == .running && f.model.active?.label() == "Synthetic chapter")
        #expect(await f.model.stop())
        #expect(await f.model.start(project: "thesis"))
        let plain = try f.server.mutations.last!.body()
        #expect(plain["itemId"] == nil && plain["title"] == nil)
        #expect(f.model.active?.label() == "#thesis")
        #expect(f.model.active?.label(BtdProject(tag: "thesis", color: "#000000", name: "Thesis 2026")) == "Thesis 2026")
    }

    @Test func oneGlobalSlotIncludesAPausedTimer() async {
        let f = TimerFixture(); defer { f.remove() }
        await f.model.refresh()
        #expect(await f.model.start(project: "work", note: "First"))
        #expect(await !f.model.start(project: "work", note: "Another project"))
        #expect(f.server.mutations.count == 1)
        #expect(await f.model.pause())
        #expect(await !f.model.start(project: "other"))
    }

    @Test func elapsedExcludesPausesAndUsesServerClockAndCompletionIsSeparate() async throws {
        let f = TimerFixture(); defer { f.remove() }
        f.server.offset = 3600
        await f.model.refresh()
        #expect(f.model.serverOffset == 3600)
        #expect(await f.model.start(project: "work", note: "Project"))
        f.clock.advance(12)
        #expect(f.model.elapsed() == 12)
        #expect(await f.model.pause())
        f.clock.advance(20)
        #expect(f.model.elapsed() == 12)
        #expect(await f.model.resume())
        f.clock.advance(8)
        #expect(f.model.display() == "00:00:20")
        #expect(await f.model.stop())
        let stopped = try #require(f.model.completionSession)
        #expect(stopped.elapsed(at: f.server.time) == 20)
        #expect(stopped.segments.count == 2)
        #expect(stopped.stopReason == .manual)
        #expect(f.model.active == nil)
        f.model.clearCompletion()
        #expect(f.model.completionSession == nil)
        #expect(f.model.sessions.first?.id == stopped.id)
    }

    @Test func sleepPausesAtLastHeartbeatAndWakeWithinLimitResumesTheSameSession() async throws {
        let f = TimerFixture(); defer { f.remove() }
        f.server.pausesOnExpiry = true
        await f.model.refresh(); #expect(await f.model.start(project: "work", note: "Project"))
        let id = try #require(f.model.active?.id)
        f.clock.advance(10); await f.model.poll()
        f.clock.advance(20 * 60) // Asleep: no polls, the lease lapses.
        f.model.returnFromAway()
        #expect(f.model.returningFromAway)
        await f.model.poll()
        #expect(f.model.active?.status == .paused) // Waits a moment for a link to cancel it.
        f.clock.advance(2); await f.model.poll()
        #expect(!f.model.returningFromAway)
        #expect(f.model.active?.id == id)
        #expect(f.model.active?.status == .running)
        #expect(f.model.active?.segments.count == 2)
        #expect(f.model.recoverySession == nil)
        #expect(f.server.mutations.last?.action == .resume)
        f.clock.advance(5)
        #expect(f.model.elapsed() == 15)
        f.clock.advance(5); await f.model.poll()
        #expect(f.server.heartbeats.last?.0 == id) // Resuming grants heartbeat ownership again.
    }

    @Test func wakeAfterTheLimitAsksInsteadAndManualPausesNeverResume() async throws {
        let f = TimerFixture(); defer { f.remove() }
        f.server.pausesOnExpiry = true
        await f.model.refresh(); #expect(await f.model.start(project: "work", note: "Project"))
        f.clock.advance(31 * 60)
        f.model.returnFromAway(); f.clock.advance(2); await f.model.poll()
        #expect(f.model.active?.status == .paused)
        #expect(f.model.recoverySession?.id == f.model.active?.id)
        #expect(f.server.mutations.last?.action == .start)
        #expect(await f.model.continueRecovery())
        #expect(f.model.active?.status == .running)
        #expect(await f.model.pause())
        f.clock.advance(60)
        f.model.returnFromAway(); f.clock.advance(2); await f.model.poll()
        #expect(f.model.active?.status == .paused)
        #expect(f.model.active?.pauseReason == .manual)
        #expect(f.server.mutations.last?.action == .pause)
    }

    @Test func aLinkCancelsTheAutomaticResume() async throws {
        let f = TimerFixture(); defer { f.remove() }
        f.server.pausesOnExpiry = true
        await f.model.refresh(); #expect(await f.model.start(project: "work", note: "Project"))
        f.clock.advance(60)
        f.model.returnFromAway(); f.model.cancelReturnFromAway()
        f.clock.advance(2); await f.model.poll()
        #expect(f.model.active?.status == .paused)
        #expect(f.server.mutations.last?.action == .start)
        #expect(await f.model.stop())
        #expect(f.model.completionSession?.segments.count == 1) // No sliver interval before the stop.
    }

    @Test func lockPausesAsAwayAndStartSendsTheLocalTimeZone() async throws {
        let f = TimerFixture(); defer { f.remove() }
        f.server.pausesOnExpiry = true
        await f.model.refresh()
        #expect(await f.model.start(project: "work"))
        #expect(f.server.mutations.last?.timeZone == TimeZone.current.identifier)
        #expect(try f.server.mutations.last?.body()["timeZone"] != nil)
        #expect(await f.model.pauseForAway())
        let pause = try #require(f.server.mutations.last)
        #expect(pause.action == .pause)
        #expect(pause.reason == "away")
        #expect(f.model.active?.pauseReason == .away)
        #expect(await !f.model.pauseForAway()) // Already paused: nothing to send.
        f.clock.advance(120)
        f.model.returnFromAway(); f.clock.advance(2); await f.model.poll()
        #expect(f.model.active?.status == .running)
    }

    @Test func heartbeatFailureFreezesThenReconnectSweepsWithoutResuming() async throws {
        let f = TimerFixture(); defer { f.remove() }
        await f.model.refresh(); #expect(await f.model.start(project: "work", note: "Project"))
        f.clock.advance(10); await f.model.poll()
        #expect(f.server.heartbeats.count == 1)
        #expect(f.model.active?.lastHeartbeatAt == f.clock.date)
        f.clock.advance(10); f.server.heartbeatFailure = URLError(.notConnectedToInternet)
        await f.model.poll()
        #expect(!f.model.online)
        #expect(f.model.elapsed() == 10)
        f.clock.advance(100)
        #expect(f.model.elapsed() == 10)
        f.server.heartbeatFailure = nil
        await f.model.poll()
        #expect(f.model.online)
        #expect(f.model.active == nil)
        let recovery = try #require(f.model.recoverySession)
        #expect(recovery.status == .stopped)
        #expect(recovery.stopReason == .disconnected)
        #expect(recovery.elapsed(at: f.server.time) == 10)
        #expect(f.server.heartbeats.count == 2)
        #expect(await !f.model.continueRecovery())
        #expect(f.server.heartbeats.count == 2)
        #expect(f.model.completionSession == nil)
        f.model.clearRecovery(); #expect(f.model.recoverySession == nil)
    }

    @Test func taskChangeStopKeepsTimeAndOffersReassignmentWithoutRecovery() async throws {
        let f = TimerFixture(); defer { f.remove() }
        await f.model.refresh(); #expect(await f.model.start(project: "work", note: "Project"))
        f.clock.advance(10); await f.model.poll()
        f.clock.advance(4); f.server.end(at: f.server.time, reason: .taskChanged)
        await f.model.poll()
        #expect(f.model.active == nil)
        let ended = try #require(f.model.taskChangedSession)
        #expect(ended.stopReason == .taskChanged)
        #expect(ended.elapsed(at: f.server.time) == 14)
        #expect(f.model.recoverySession == nil)
        #expect(f.model.completionSession == nil)
        let restarted = ProjectTimerModel(directory: f.folder, transport: f.server, deviceId: "device-a", now: { f.clock.date })
        #expect(restarted.taskChangedSession?.id == ended.id)
        #expect(await f.model.edit(session: ended, project: "replacement", segments: ended.segments))
        #expect(f.model.taskChangedSession == nil)
        #expect(f.model.allSessions.first { $0.id == ended.id }?.project == "replacement")
    }

    @Test func otherDevicesTaskChangeStopIsAlsoReported() async throws {
        let f = TimerFixture(device: "device-b"); defer { f.remove() }
        f.server.state.active = .init(id: UUID().uuidString, project: "work", title: "Elsewhere",
            deviceId: "device-a", startedAt: f.server.time, lastHeartbeatAt: f.server.time,
            segments: [.init(start: f.server.time)], revision: 1)
        f.server.state.sessions = [f.server.state.active!]
        await f.model.refresh()
        f.clock.advance(5); f.server.end(at: f.server.time, reason: .taskChanged)
        await f.model.refresh()
        #expect(f.model.taskChangedSession?.title == "Elsewhere")
        f.model.clearTaskChanged(); #expect(f.model.taskChangedSession == nil)
    }

    @Test func reconnectBeforeLeaseRequiresExplicitContinue() async {
        let f = TimerFixture(); defer { f.remove() }
        await f.model.refresh(); #expect(await f.model.start(project: "work", note: "Project"))
        f.clock.advance(10); f.server.readFailure = URLError(.networkConnectionLost)
        await f.model.poll()
        f.server.readFailure = nil; f.clock.advance(2)
        await f.model.poll()
        #expect(f.model.online)
        #expect(f.model.recoverySession?.status == .running)
        #expect(f.model.elapsed() == 0)
        #expect(f.server.heartbeats.isEmpty)
        #expect(await f.model.continueRecovery())
        #expect(f.server.heartbeats.count == 1)
        #expect(f.model.recoverySession == nil)
        #expect(f.model.elapsed() == 12)
        f.clock.advance(10); await f.model.poll()
        #expect(f.server.heartbeats.count == 2)
    }

    @Test func restartAndCachedOfflineStateNeverAdoptAndDirectoryIsScoped() async throws {
        let f = TimerFixture(); defer { f.remove() }
        f.server.offset = 3600
        await f.model.refresh(); #expect(await f.model.start(project: "work", note: "Project"))
        f.clock.advance(10); await f.model.poll()
        let offline = ProjectTimerModel(directory: f.folder, api: nil)
        #expect(offline.deviceId == "device-a")
        #expect(!offline.online)
        #expect(offline.active?.id == f.model.active?.id)
        #expect(offline.elapsed(at: f.clock.date) == 10)
        let original = try Data(contentsOf: f.folder.appendingPathComponent("project-timer.json"))
        #expect(await !offline.stop())
        #expect(try Data(contentsOf: f.folder.appendingPathComponent("project-timer.json")) == original)
        let clock = f.clock
        let restarted = ProjectTimerModel(directory: f.folder, transport: f.server, now: { clock.date })
        f.clock.advance(10); await restarted.poll()
        #expect(restarted.recoverySession?.id == f.model.active?.id)
        #expect(f.server.heartbeats.count == 1)
        #expect(await restarted.continueRecovery())
        #expect(f.server.heartbeats.count == 2)
        let otherDirectory = f.folder.appendingPathComponent("other-account")
        let other = ProjectTimerModel(directory: otherDirectory)
        #expect(other.active == nil && other.sessions.isEmpty)
        #expect(other.deviceId != offline.deviceId)
        let anotherDevice = ProjectTimerModel(directory: f.folder, transport: f.server, deviceId: "other-device")
        #expect(anotherDevice.active == nil)
    }

    @Test func lostStartReplyIsPersistedAndOnlyIdenticalExplicitRetryIsAllowed() async throws {
        let f = TimerFixture(); defer { f.remove() }
        await f.model.refresh(); f.server.loseMutationReply = true
        #expect(await !f.model.start(project: "work", note: "Only one project"))
        let uncertain = try #require(f.model.pendingMutation)
        #expect(!f.model.online)
        #expect(f.server.state.sessions.count == 1)
        await f.model.refresh()
        #expect(await !f.model.stop())
        #expect(f.server.mutations.count == 1)
        let clock = f.clock
        let restarted = ProjectTimerModel(directory: f.folder, transport: f.server, now: { clock.date })
        #expect(restarted.pendingMutation == uncertain)
        await restarted.refresh()
        #expect(f.server.mutations.count == 1) // reconnect/restart never automatically replays
        #expect(await restarted.retryPendingMutation())
        #expect(f.server.mutations.count == 2)
        #expect(f.server.mutations[0] == f.server.mutations[1])
        #expect(try f.server.mutations[0].body() == f.server.mutations[1].body())
        #expect(f.server.state.sessions.count == 1)
        #expect(!restarted.hasPendingMutation)
        #expect(restarted.recoverySession?.status == .running) // retry does not silently adopt
        #expect(f.server.heartbeats.isEmpty)
    }

    @Test func lostStopReplyPromptsOnlyAfterAcknowledgedRetry() async throws {
        let f = TimerFixture(); defer { f.remove() }
        await f.model.refresh(); #expect(await f.model.start(project: "work", note: "Project"))
        f.clock.advance(5); f.server.loseMutationReply = true
        #expect(await !f.model.stop())
        #expect(f.model.completionSession == nil)
        let pending = try #require(f.model.pendingMutation)
        await f.model.refresh()
        #expect(await f.model.retryPendingMutation())
        #expect(f.server.mutations.last == pending)
        #expect(f.model.completionSession?.elapsed(at: f.server.time) == 5)
    }

    @Test func logRecordsAStoppedSessionAndRefusesOverlap() async throws {
        let f = TimerFixture(); defer { f.remove() }
        await f.model.refresh()
        let item = PlaneItem(id: UUID().uuidString.lowercased(), projectId: UUID().uuidString.lowercased(), identifier: "SYN-1", title: "Synthetic item"), base = f.clock.date.addingTimeInterval(-7200)
        let segments = [ProjectTimerSegment(start: base, end: base.addingTimeInterval(600))]
        #expect(await f.model.log(project: "work", item: item, segments: segments))
        let sent = try #require(f.server.mutations.last)
        #expect(sent.action == .log && sent.project == "work" && sent.itemId == item.id && sent.title == "Synthetic item" && sent.segments == segments && sent.sessionId == nil)
        #expect(try sent.body()["deviceId"] != nil)
        #expect(f.model.sessions.first?.status == .stopped)
        #expect(await !f.model.log(project: "work", segments: [ProjectTimerSegment(start: base.addingTimeInterval(300), end: base.addingTimeInterval(900))]))
        #expect(await !f.model.log(project: "  ", segments: segments))
        #expect(!f.model.hasPendingMutation)
    }

    @Test func editsUseExpectedRevisionAndDefinitiveConflictsAllowNewOperation() async throws {
        let f = TimerFixture(); defer { f.remove() }
        await f.model.refresh(); #expect(await f.model.start(project: "work", note: "Project"))
        let running = try #require(f.model.active)
        #expect(await !f.model.delete(session: running))
        f.clock.advance(10); #expect(await f.model.stop())
        let stopped = try #require(f.model.sessions.first)
        let segments = [ProjectTimerSegment(start: stopped.startedAt, end: stopped.startedAt.addingTimeInterval(20))]
        f.server.mutationRejection = BtdError.server(409)
        #expect(await !f.model.edit(session: stopped, segments: segments))
        let rejected = try #require(f.server.mutations.last)
        #expect(rejected.expectedRevision == stopped.revision)
        #expect(!f.model.hasPendingMutation)
        f.server.mutationRejection = nil
        #expect(await f.model.edit(session: stopped, project: "moved", segments: segments))
        #expect(f.server.mutations.last?.operationId != rejected.operationId)
        let edited = try #require(f.model.sessions.first)
        #expect(edited.project == "moved")
        #expect(edited.elapsed(at: f.server.time.addingTimeInterval(100)) == 20)
        #expect(await f.model.split(session: edited, at: edited.startedAt.addingTimeInterval(5)))
        #expect(f.server.mutations.last?.expectedRevision == edited.revision)
        let splitLeft = try #require(f.model.sessions.first { $0.id == edited.id })
        #expect(f.model.sessions.count == 2)
        #expect(await f.model.delete(session: splitLeft))
        let splitRight = try #require(f.model.sessions.first)
        #expect(await f.model.delete(session: splitRight))
        #expect(f.model.sessions.isEmpty)
    }

    @Test func otherDeviceCanBeStoppedButNeverHeartbeatedPausedOrResumed() async {
        let f = TimerFixture(); defer { f.remove() }
        await f.model.refresh(); #expect(await f.model.start(project: "work", note: "Project"))
        let clock = f.clock
        let other = ProjectTimerModel(directory: f.folder.appendingPathComponent("device-b"), transport: f.server,
                                      deviceId: "device-b", now: { clock.date })
        f.clock.advance(10); await other.poll()
        #expect(other.recoverySession == nil)
        #expect(await !other.pause())
        #expect(await !other.resume())
        #expect(f.server.heartbeats.isEmpty)
        #expect(await other.stop())
        #expect(other.completionSession?.deviceId == "device-a")
        #expect(f.server.mutations.last?.deviceId == "device-b")
    }

    @Test func suspensionInvalidatesLateReplyAndNeverHeartbeatsInBackground() async throws {
        let f = TimerFixture(); defer { f.remove() }
        await f.model.refresh(); #expect(await f.model.start(project: "work", note: "Project"))
        f.server.holdRead = true
        let request = Task { await f.model.refresh() }
        for _ in 0..<100 where f.server.heldRead == nil { await Task.yield() }
        let held = try #require(f.server.heldRead)
        f.model.suspend()
        f.server.end(at: f.server.time, reason: .manual)
        held.resume(returning: f.server.snapshot())
        await request.value
        #expect(!f.model.online)
        #expect(f.model.active != nil) // cancelled generation's stopped reply was ignored
        let reads = f.server.reads
        f.clock.advance(10); await f.model.poll()
        #expect(f.server.reads == reads)
        #expect(f.server.heartbeats.isEmpty)
        #expect(f.model.elapsed() == 0)
    }

    @Test func runnerCanRestartButDoesNotAdoptAfterSuspension() async throws {
        let f = TimerFixture(); defer { f.remove() }
        await f.model.refresh(); #expect(await f.model.start(project: "work", note: "Project"))
        f.model.startPolling()
        for _ in 0..<100 where f.server.reads < 2 { await Task.yield() }
        #expect(f.server.reads >= 2)
        f.model.suspend()
        f.clock.advance(10)
        let previous = f.server.reads
        f.model.startPolling()
        for _ in 0..<100 where f.server.reads == previous { await Task.yield() }
        #expect(f.server.reads > previous)
        #expect(f.model.recoverySession != nil)
        #expect(f.server.heartbeats.isEmpty)
        f.model.suspend()
    }

    @Test func invalidCaptureAndStoppedSegmentValidationDoNotSendRequests() async throws {
        let f = TimerFixture(); defer { f.remove() }
        await f.model.refresh()
        #expect(await !f.model.start(project: ""))
        #expect(await !f.model.start(project: "work", note: "two\nlines"))
        #expect(await !f.model.start(project: "work", note: String(repeating: "x", count: 256)))
        #expect(f.server.mutations.isEmpty)
        #expect(await f.model.start(project: "work", note: "Project"))
        f.clock.advance(10); #expect(await f.model.stop())
        let stopped = try #require(f.model.sessions.first)
        let count = f.server.mutations.count
        #expect(await !f.model.edit(session: stopped, segments: [.init(start: f.clock.date)]))
        #expect(await !f.model.edit(session: stopped, segments: [.init(start: f.clock.date, end: f.clock.date)]))
        #expect(await !f.model.edit(session: stopped, project: " ", segments: stopped.segments))
        #expect(await !f.model.split(session: stopped, at: stopped.startedAt))
        #expect(f.server.mutations.count == count)
    }

    @Test func taskRefreshDoesNotHoldBusyGuardOrStarveHeartbeats() async throws {
        let f = TimerFixture(); defer { f.remove() }
        var continuation: CheckedContinuation<Void, Never>?
        f.model.onTasksChanged = { await withCheckedContinuation { continuation = $0 } }
        await f.model.refresh()
        let starting = Task { await f.model.start(project: "work", note: "Slow task refresh") }
        for _ in 0..<100 where continuation == nil { await Task.yield() }
        let held = try #require(continuation)
        #expect(!f.model.busy)
        f.clock.advance(10); await f.model.poll()
        #expect(f.server.heartbeats.count == 1)
        f.clock.advance(10); await f.model.poll()
        #expect(f.server.heartbeats.count == 2)
        held.resume()
        #expect(await starting.value)
    }

    @Test func expiredLostStartReplyRetryReturnsStoppedStateAndNeverOwnsLease() async throws {
        let f = TimerFixture(); defer { f.remove() }
        await f.model.refresh(); f.server.loseMutationReply = true
        #expect(await !f.model.start(project: "work", note: "Lost expired start"))
        let pending = try #require(f.model.pendingMutation)
        f.clock.advance(35)
        await f.model.refresh()
        #expect(f.model.active == nil)
        #expect(await f.model.retryPendingMutation())
        #expect(f.server.mutations.last == pending)
        #expect(f.model.active == nil)
        #expect(f.model.sessions.count == 1)
        #expect(f.model.sessions.first?.stopReason == .disconnected)
        #expect(f.model.completionSession == nil)
        f.clock.advance(10); await f.model.poll()
        #expect(f.server.heartbeats.isEmpty)
        #expect(!f.model.hasPendingMutation)
    }

    @Test func cachePreservesCompletionRecoveryErrorsClockAndFullSegments() async throws {
        let f = TimerFixture(); defer { f.remove() }
        f.server.offset = 3600
        await f.model.refresh(); #expect(await f.model.start(project: "work", note: "Cached project"))
        f.clock.advance(10); #expect(await f.model.pause())
        f.clock.advance(5); #expect(await f.model.resume())
        f.clock.advance(8); #expect(await f.model.stop())
        let stopped = try #require(f.model.completionSession)
        f.server.readFailure = URLError(.notConnectedToInternet)
        await f.model.refresh()
        let failure = try #require(f.model.error)
        let cached = ProjectTimerModel(directory: f.folder)
        #expect(cached.error == failure)
        #expect(cached.serverOffset == 3600)
        #expect(cached.completionSession == stopped)
        #expect(cached.sessions.first?.segments == stopped.segments)
        #expect(cached.elapsed(for: stopped, at: f.clock.date) == 18)
        cached.clearCompletion()
        #expect(ProjectTimerModel(directory: f.folder).completionSession == nil)
    }

    @Test func pausedLeaseStillNeedsHeartbeatAndServerRestartRequiresCorrection() async throws {
        let f = TimerFixture(); defer { f.remove() }
        await f.model.refresh(); #expect(await f.model.start(project: "work", note: "Paused project"))
        f.clock.advance(8); #expect(await f.model.pause())
        f.clock.advance(10); await f.model.poll()
        #expect(f.server.heartbeats.count == 1)
        #expect(f.model.elapsed() == 8)
        // A fresh server process closes all active sessions at their last heartbeat.
        f.server.end(at: f.server.state.active!.lastHeartbeatAt, reason: .disconnected)
        await f.model.poll()
        let recovery = try #require(f.model.recoverySession)
        #expect(recovery.status == .stopped)
        #expect(recovery.elapsed(at: f.server.time) == 8)
        #expect(await !f.model.continueRecovery())
        let cached = ProjectTimerModel(directory: f.folder)
        #expect(cached.recoverySession == recovery)
        cached.clearRecovery()
        #expect(ProjectTimerModel(directory: f.folder).recoverySession == nil)
    }

    @Test(arguments: [408, 425, 429, 500])
    func ambiguousHTTPFailuresRemainPendingWithoutAutomaticReplay(status: Int) async throws {
        let f = TimerFixture(); defer { f.remove() }
        await f.model.refresh(); f.server.mutationRejection = BtdError.server(status)
        #expect(await !f.model.start(project: "work", note: "Uncertain request"))
        let pending = try #require(f.model.pendingMutation)
        #expect(!f.model.online)
        f.server.mutationRejection = nil
        await f.model.poll(); await f.model.poll()
        #expect(f.server.mutations.count == 1)
        #expect(await f.model.retryPendingMutation())
        #expect(f.server.mutations.last == pending)
        // Even a successful retry requires an explicit recovery decision.
        #expect(f.model.recoverySession?.id == f.model.active?.id)
        f.clock.advance(10); await f.model.poll()
        #expect(f.server.heartbeats.isEmpty)
    }

    @Test func liveRecoveryCannotBeDismissedAndOtherDeviceCannotContinueIt() async {
        let f = TimerFixture(); defer { f.remove() }
        await f.model.refresh(); #expect(await f.model.start(project: "work", note: "Own live recovery"))
        f.server.readFailure = URLError(.networkConnectionLost); await f.model.refresh()
        f.model.clearRecovery()
        #expect(f.model.recoverySession != nil)
        f.server.readFailure = nil; await f.model.refresh()
        let clock = f.clock
        let other = ProjectTimerModel(directory: f.folder.appendingPathComponent("peer"), transport: f.server,
                                      deviceId: "peer", now: { clock.date })
        await other.refresh()
        #expect(await !other.continueRecovery())
        #expect(f.server.heartbeats.isEmpty)
        #expect(await f.model.continueRecovery())
        #expect(f.model.recoverySession == nil)
    }

    @Test(arguments: [BtdError.unauthorized, BtdError.forbidden])
    func definitiveAuthorizationFailureFreezesWithoutRetainingMutation(failure: BtdError) async throws {
        let f = TimerFixture(); defer { f.remove() }
        await f.model.refresh(); #expect(await f.model.start(project: "work", note: "Authorization fixture"))
        f.clock.advance(10); await f.model.poll()
        f.clock.advance(5); f.server.mutationRejection = failure
        #expect(await !f.model.pause())
        #expect(!f.model.online && !f.model.hasPendingMutation)
        #expect(f.model.elapsed() == 10)
        #expect(f.model.recoverySession?.id == f.model.active?.id)
        let restored = ProjectTimerModel(directory: f.folder)
        #expect(restored.error == failure.localizedDescription)
        #expect(restored.pendingMutation == nil)
        let sent = f.server.mutations.count
        #expect(await !f.model.stop())
        #expect(f.server.mutations.count == sent)
    }

    @Test func cacheWriteFailureNeverSendsOrCreatesAnOfflineQueue() async throws {
        let f = TimerFixture(); defer { f.remove() }
        await f.model.refresh()
        let file = f.folder.appendingPathComponent("project-timer.json")
        try FileManager.default.removeItem(at: file)
        try FileManager.default.createDirectory(at: file, withIntermediateDirectories: false)
        #expect(await !f.model.start(project: "work", note: "Unpersistable request"))
        #expect(f.model.online && !f.model.hasPendingMutation && !f.model.busy)
        #expect(f.server.mutations.isEmpty)
        try FileManager.default.removeItem(at: file)
        #expect(await f.model.start(project: "work", note: "Explicit new request"))
        #expect(f.server.mutations.count == 1)
    }

    @Test func suspendedMutationReplyCannotAdoptOrClearPersistedUncertainty() async throws {
        let f = TimerFixture(); defer { f.remove() }
        await f.model.refresh(); f.server.holdMutation = true
        let request = Task { await f.model.start(project: "work", note: "Late start reply") }
        for _ in 0..<100 where f.server.heldMutation == nil { await Task.yield() }
        let held = try #require(f.server.heldMutation)
        let pending = try #require(f.model.pendingMutation)
        f.model.suspend()
        held.resume(returning: f.server.snapshot())
        #expect(await !request.value)
        #expect(!f.model.online && !f.model.busy && f.model.active == nil)
        #expect(f.model.pendingMutation == pending)
        f.server.holdMutation = false
        let clock = f.clock
        let restarted = ProjectTimerModel(directory: f.folder, transport: f.server, now: { clock.date })
        await restarted.poll()
        #expect(restarted.recoverySession?.status == .running)
        #expect(await restarted.retryPendingMutation())
        #expect(f.server.mutations == [pending, pending])
        f.clock.advance(10); await restarted.poll()
        #expect(f.server.heartbeats.isEmpty)
    }

    @Test func legacyCacheWithoutOffsetOrErrorRemainsReadable() async throws {
        let f = TimerFixture(); defer { f.remove() }
        await f.model.refresh(); #expect(await f.model.start(project: "work", note: "Legacy cache"))
        let file = f.folder.appendingPathComponent("project-timer.json")
        var json = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        json.removeValue(forKey: "serverOffset"); json.removeValue(forKey: "error")
        json.removeValue(forKey: "historySessions"); json.removeValue(forKey: "historyCursor")
        json.removeValue(forKey: "historyLoaded")
        try JSONSerialization.data(withJSONObject: json).write(to: file)
        let restored = ProjectTimerModel(directory: f.folder)
        #expect(restored.active == f.model.active)
        #expect(restored.serverOffset == 0 && restored.error == nil)
        #expect(!restored.historyLoaded && restored.historySessions.isEmpty && restored.historyCursor == nil)
        #expect(restored.recoverySession?.id == f.model.active?.id)
        #expect(!restored.online)
    }
    @Test func paginatedHistoryMergesFreshRecentAndPersistsScopedCache() async throws {
        let f = TimerFixture(); defer { f.remove() }
        f.server.addHistory(405)
        await f.model.refresh()
        #expect(f.model.sessions.count == 200)
        #expect(!f.model.historyLoaded && f.model.hasMoreHistory)
        #expect(await f.model.loadHistory())
        #expect(f.model.historyLoaded && f.model.historyCursor == "opaque:200")
        #expect(f.model.allSessions.count == 200)
        #expect(await f.model.loadHistory())
        #expect(f.model.historySessions.count == 400)
        #expect(await f.model.loadHistory())
        #expect(f.model.allSessions.count == 405 && !f.model.hasMoreHistory)
        #expect(f.server.historyReads == [nil, "opaque:200", "opaque:400"])
        #expect(await f.model.loadHistory()) // exhausted is a no-op
        #expect(f.server.historyReads.count == 3)
        let latest = try #require(f.server.sortedSessions().first)
        let index = try #require(f.server.state.sessions.firstIndex { $0.id == latest.id })
        f.server.state.sessions[index].title = "Fresh recent title"
        f.server.state.sessions[index].revision += 1
        await f.model.refresh()
        #expect(f.model.allSessions.first?.title == "Fresh recent title")
        #expect(f.model.allSessions.count == 405)
        let cached = ProjectTimerModel(directory: f.folder)
        #expect(cached.historyLoaded && !cached.hasMoreHistory)
        #expect(cached.allSessions == f.model.allSessions)
        #expect(!cached.online)
        let otherScope = ProjectTimerModel(directory: f.folder, transport: f.server, scope: "other")
        #expect(!otherScope.historyLoaded && otherScope.historySessions.isEmpty)
        // A reset replaces accumulated pages, removing remotely deleted old rows.
        let oldest = try #require(f.model.allSessions.last)
        f.server.state.sessions.removeAll { $0.id == oldest.id }
        #expect(await f.model.loadHistory(reset: true))
        #expect(f.model.historySessions.count == 200)
        #expect(!f.model.allSessions.contains { $0.id == oldest.id })
        #expect(f.model.hasMoreHistory)
    }

    @Test func oldHistoryEditSplitDeleteUseAffectedRecordsOutsideRecentWindow() async throws {
        let f = TimerFixture(); defer { f.remove() }
        f.server.addHistory(205)
        await f.model.refresh()
        #expect(await f.model.loadHistory())
        #expect(await f.model.loadHistory())
        let oldest = try #require(f.model.allSessions.last)
        #expect(!f.model.sessions.contains { $0.id == oldest.id })
        let reassigned = "reassigned"
        let segments = [ProjectTimerSegment(start: oldest.startedAt, end: oldest.startedAt.addingTimeInterval(40))]
        #expect(await f.model.edit(session: oldest, project: reassigned, segments: segments))
        let edited = try #require(f.model.allSessions.first { $0.id == oldest.id })
        #expect(edited.project == reassigned && edited.revision == oldest.revision + 1)
        #expect(edited.segments == segments)
        #expect(await f.model.split(session: edited, at: edited.startedAt.addingTimeInterval(10)))
        let pieces = f.model.allSessions.filter { $0.project == reassigned }
        #expect(pieces.count == 2)
        #expect(pieces.reduce(0) { $0 + $1.elapsed(at: segments[0].end!) } == 40)
        #expect(f.model.sessions.count == 200 && f.model.allSessions.count == 206)
        for piece in pieces { #expect(await f.model.delete(session: piece)) }
        #expect(!f.model.allSessions.contains { $0.project == reassigned })
        #expect(ProjectTimerModel(directory: f.folder).allSessions == f.model.allSessions)
    }

    @Test func lostStopCompletionSurvivesMoreThan200NewerSessionsAndRestart() async throws {
        let f = TimerFixture(); defer { f.remove() }
        await f.model.refresh(); #expect(await f.model.start(project: "work", note: "Old stop"))
        f.clock.advance(5); f.server.loseMutationReply = true
        #expect(await !f.model.stop())
        let pending = try #require(f.model.pendingMutation)
        let id = try #require(pending.sessionId)
        f.server.addHistory(205)
        let clock = f.clock
        let restarted = ProjectTimerModel(directory: f.folder, transport: f.server, now: { clock.date })
        await restarted.refresh()
        #expect(!restarted.sessions.contains { $0.id == id })
        #expect(restarted.recoverySession?.status == .stopped)
        #expect(f.server.sessionReads == [id])
        #expect(restarted.completionSession == nil)
        #expect(await restarted.retryPendingMutation())
        #expect(restarted.completionSession?.id == id)
        #expect(restarted.completionSession?.elapsed(at: f.server.time) == 5)
        #expect(restarted.recoverySession == nil)
        #expect(ProjectTimerModel(directory: f.folder).completionSession == restarted.completionSession)
        #expect(f.server.heartbeats.isEmpty)
    }

    @Test func oldRecoveryLookupAndCorrectionsNeverAdoptLease() async throws {
        let f = TimerFixture(); defer { f.remove() }
        await f.model.refresh(); #expect(await f.model.start(project: "work", note: "Old disconnected"))
        let id = try #require(f.model.active?.id)
        f.clock.advance(10); await f.model.poll()
        f.server.readFailure = URLError(.networkConnectionLost); await f.model.refresh()
        f.server.readFailure = nil; f.clock.advance(40)
        f.server.addHistory(205)
        await f.model.refresh()
        let ended = try #require(f.model.recoverySession)
        #expect(ended.id == id && ended.status == .stopped && ended.stopReason == .disconnected)
        #expect(!f.model.sessions.contains { $0.id == id })
        #expect(f.server.sessionReads == [id])
        let segments = [ProjectTimerSegment(start: ended.startedAt, end: ended.startedAt.addingTimeInterval(20))]
        #expect(await f.model.edit(session: ended, segments: segments))
        #expect(f.model.recoverySession?.segments == segments)
        #expect(ProjectTimerModel(directory: f.folder).recoverySession == f.model.recoverySession)
        let corrected = try #require(f.model.recoverySession)
        #expect(await f.model.delete(session: corrected))
        #expect(f.model.recoverySession == nil)
        #expect(f.server.heartbeats.count == 1)
    }

    @Test func expiredLostStartAffectedRecordOffersRecoveryOutsideRecentWindow() async throws {
        let f = TimerFixture(); defer { f.remove() }
        await f.model.refresh(); f.server.loseMutationReply = true
        #expect(await !f.model.start(project: "work", note: "Expired lost start"))
        f.clock.advance(40); f.server.sweep(); f.server.addHistory(205)
        await f.model.refresh()
        #expect(f.model.recoverySession == nil)
        #expect(await f.model.retryPendingMutation())
        #expect(f.model.recoverySession?.stopReason == .disconnected)
        #expect(f.model.recoverySession?.status == .stopped)
        #expect(f.model.active == nil && f.model.completionSession == nil)
        #expect(f.server.heartbeats.isEmpty)
    }

    @Test func slowHistoryDoesNotStarveHeartbeatAndMutationInvalidatesItsPage() async throws {
        let f = TimerFixture(); defer { f.remove() }
        await f.model.refresh(); #expect(await f.model.start(project: "work", note: "Heartbeat during history"))
        f.server.holdHistory = true
        let request = Task { await f.model.loadHistory() }
        for _ in 0..<100 where f.server.heldHistory == nil { await Task.yield() }
        let held = try #require(f.server.heldHistory)
        #expect(f.model.historyLoading && !f.model.busy)
        f.clock.advance(10); await f.model.poll()
        #expect(f.server.heartbeats.count == 1)
        let stale = f.server.snapshot().sessions
        #expect(await f.model.stop())
        held.resume(returning: .init(sessions: stale))
        #expect(await !request.value)
        #expect(!f.model.historyLoading && !f.model.historyLoaded)
        #expect(f.model.allSessions.first?.status == .stopped)
        f.server.holdHistory = false
        #expect(await f.model.loadHistory())
    }

    @Test func suspensionInvalidatesHistoryAndRecoveryLookupReplies() async throws {
        let f = TimerFixture(); defer { f.remove() }
        await f.model.refresh(); #expect(await f.model.start(project: "work", note: "Late reads"))
        let original = try #require(f.model.active)
        f.server.end(at: f.server.time, reason: .disconnected); f.server.addHistory(205)
        f.server.holdSession = true; f.server.holdHistory = true
        let lookup = Task { await f.model.refresh() }
        let history = Task { await f.model.loadHistory() }
        for _ in 0..<100 where f.server.heldSession == nil || f.server.heldHistory == nil { await Task.yield() }
        let heldLookup = try #require(f.server.heldSession)
        let heldHistory = try #require(f.server.heldHistory)
        f.model.suspend()
        heldLookup.resume(returning: original)
        heldHistory.resume(returning: .init(sessions: [original], nextCursor: "late"))
        await lookup.value
        #expect(await !history.value)
        #expect(!f.model.historyLoading && !f.model.historyLoaded && !f.model.online)
        #expect(f.model.historySessions.isEmpty && f.model.historyCursor == nil)
        #expect(f.model.recoverySession == nil)
        #expect(f.server.heartbeats.isEmpty)
    }

}
