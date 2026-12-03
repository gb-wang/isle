import Foundation

public struct ProjectTimerSegment: Codable, Equatable, Sendable {
    public var start: Date
    public var end: Date?
    public init(start: Date, end: Date? = nil) { self.start = start; self.end = end }
}

public struct ProjectTimerSession: Codable, Equatable, Sendable, Identifiable {
    public enum Status: String, Codable, Sendable { case running, paused, stopped }
    public enum StopReason: String, Codable, Sendable { case manual, disconnected, taskChanged }
    /// `away` covers sleep, lock and a lapsed lease; the owner may resume it on return.
    public enum PauseReason: String, Codable, Sendable { case manual, away }
    public var id: String
    /// The project's tag. Nil only for sessions recorded against a btd task that had no project.
    public var project: String?
    /// The Plane work item this time is for, when one was chosen.
    public var itemId: String?
    /// The work item's title, or the owner's note; may be empty.
    public var title: String
    public var deviceId: String
    public var startedAt: Date
    public var endedAt: Date?
    public var status: Status
    public var lastHeartbeatAt: Date
    public var stopReason: StopReason?
    public var pauseReason: PauseReason?
    public var segments: [ProjectTimerSegment]
    public var revision: Int

    public init(id: String, project: String?, itemId: String? = nil, title: String = "", deviceId: String, startedAt: Date,
                endedAt: Date? = nil, status: Status = .running, lastHeartbeatAt: Date,
                stopReason: StopReason? = nil, pauseReason: PauseReason? = nil, segments: [ProjectTimerSegment], revision: Int) {
        self.id = id; self.project = project; self.itemId = itemId; self.title = title; self.deviceId = deviceId
        self.startedAt = startedAt; self.endedAt = endedAt; self.status = status
        self.lastHeartbeatAt = lastHeartbeatAt; self.stopReason = stopReason; self.pauseReason = pauseReason
        self.segments = segments; self.revision = revision
    }
    enum CodingKeys: String, CodingKey {
        case id, project, itemId, title, deviceId, startedAt, endedAt, status, lastHeartbeatAt, stopReason, pauseReason, segments, revision
    }
    private enum LegacyKeys: String, CodingKey { case taskTitle }
    /// Reads a session cached before tasks moved to Plane too: its task title becomes the title.
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        project = try c.decodeIfPresent(String.self, forKey: .project); itemId = try c.decodeIfPresent(String.self, forKey: .itemId)
        title = try c.decodeIfPresent(String.self, forKey: .title)
            ?? (try? decoder.container(keyedBy: LegacyKeys.self).decodeIfPresent(String.self, forKey: .taskTitle)) ?? ""
        deviceId = try c.decode(String.self, forKey: .deviceId); startedAt = try c.decode(Date.self, forKey: .startedAt)
        endedAt = try c.decodeIfPresent(Date.self, forKey: .endedAt); status = try c.decode(Status.self, forKey: .status)
        lastHeartbeatAt = try c.decode(Date.self, forKey: .lastHeartbeatAt)
        stopReason = try c.decodeIfPresent(StopReason.self, forKey: .stopReason); pauseReason = try c.decodeIfPresent(PauseReason.self, forKey: .pauseReason)
        segments = try c.decode([ProjectTimerSegment].self, forKey: .segments); revision = try c.decode(Int.self, forKey: .revision)
    }
    /// What to call the session: its work item or note, else its project.
    public func label(_ project: BtdProject? = nil) -> String {
        if !title.isEmpty { return title }
        return project?.title ?? self.project.map { "#" + $0 } ?? "No project"
    }
    /// When the current pause began, for a paused session.
    public var pausedAt: Date? { status == .paused ? segments.last?.end ?? lastHeartbeatAt : nil }

    /// `at` is server time. Use the model's helper for clock offset and offline/recovery freezing.
    public func elapsed(at: Date = .now) -> TimeInterval {
        let cutoff = status == .running ? at : min(at, endedAt ?? lastHeartbeatAt)
        return segments.reduce(0) { $0 + max(0, min($1.end ?? cutoff, at).timeIntervalSince($1.start)) }
    }
    public func display(at: Date = .now) -> String { Self.display(seconds: elapsed(at: at)) }
    public static func display(seconds: TimeInterval) -> String {
        let total = Int(max(0, seconds).rounded(.down))
        return String(format: "%02d:%02d:%02d", total / 3600, (total / 60) % 60, total % 60)
    }
}

public struct ProjectTimerState: Codable, Equatable, Sendable {
    public var serverNow: Date
    public var heartbeatSeconds: TimeInterval
    public var leaseSeconds: TimeInterval
    public var active: ProjectTimerSession?
    public var sessions: [ProjectTimerSession]
    /// Current records touched by a mutation, including records outside the bounded recent window.
    public var affectedSessions: [ProjectTimerSession]?
    public init(serverNow: Date, heartbeatSeconds: TimeInterval = 10, leaseSeconds: TimeInterval = 35,
                active: ProjectTimerSession? = nil, sessions: [ProjectTimerSession] = [],
                affectedSessions: [ProjectTimerSession]? = nil) {
        self.serverNow = serverNow; self.heartbeatSeconds = heartbeatSeconds; self.leaseSeconds = leaseSeconds
        self.active = active; self.sessions = sessions; self.affectedSessions = affectedSessions
    }
}

public struct ProjectTimerHistoryPage: Codable, Equatable, Sendable {
    public var sessions: [ProjectTimerSession]
    public var nextCursor: String?
    public init(sessions: [ProjectTimerSession], nextCursor: String? = nil) {
        self.sessions = sessions; self.nextCursor = nextCursor
    }
}

/// An immutable, persistable online request. Retrying MUST reuse this entire value, not just its action.
/// `action` selects the route and is not included in the wire body.
public struct ProjectTimerMutation: Codable, Equatable, Sendable {
    public enum Action: String, Codable, Sendable { case start, pause, resume, stop, edit, split, delete, log }
    public let action: Action
    public let operationId: String
    public let deviceId: String?
    public let sessionId: String?
    public let expectedRevision: Int?
    /// Start, log and edit: the project's tag, and optionally the Plane work item and a title or note.
    public let project: String?
    public let itemId: String?
    public let title: String?
    public let segments: [ProjectTimerSegment]?
    public let at: Date?
    /// Pause only: "away" for sleep or lock.
    public let reason: String?
    /// Start only: lets the server continue the project's session from the same local day.
    public let timeZone: String?
    public init(action: Action, operationId: String = UUID().uuidString.lowercased(), deviceId: String? = nil,
                sessionId: String? = nil, expectedRevision: Int? = nil, project: String? = nil,
                itemId: String? = nil, title: String? = nil,
                segments: [ProjectTimerSegment]? = nil, at: Date? = nil, reason: String? = nil, timeZone: String? = nil) {
        self.action = action; self.operationId = operationId; self.deviceId = deviceId
        self.sessionId = sessionId; self.expectedRevision = expectedRevision; self.project = project
        self.itemId = itemId; self.title = title; self.segments = segments; self.at = at
        self.reason = reason; self.timeZone = timeZone
    }
    public func body() throws -> [String: JSONValue] {
        var value = try JSONValue.object(self)
        value.removeValue(forKey: "action")
        return value
    }
}

@MainActor public protocol ProjectTimerTransport: Sendable {
    func timerState() async throws -> ProjectTimerState
    func timerHistory(cursor: String?) async throws -> ProjectTimerHistoryPage
    func timerSession(id: String) async throws -> ProjectTimerSession
    func timerMutation(_ mutation: ProjectTimerMutation) async throws -> ProjectTimerState
    func timerHeartbeat(sessionId: String, deviceId: String) async throws -> ProjectTimerState
}

public extension ProjectTimerTransport {
    func timerHistory(cursor: String?) async throws -> ProjectTimerHistoryPage {
        throw BtdError.rejected("This transport does not support timer history.")
    }
    func timerSession(id: String) async throws -> ProjectTimerSession {
        throw BtdError.rejected("This transport does not support timer session lookup.")
    }
}
