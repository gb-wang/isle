import Foundation
import Testing
@testable import BtdKit

/// URLProtocol only records requests from this test's injected ephemeral URLSession.
private final class TimerWireRequests: @unchecked Sendable {
    private let lock = NSLock()
    private var requests: [URLRequest] = []
    func append(_ request: URLRequest) { lock.lock(); defer { lock.unlock() }; requests.append(request) }
    func take() -> [URLRequest] { lock.lock(); defer { lock.unlock() }; defer { requests = [] }; return requests }
}

private final class TimerWireProtocol: URLProtocol, @unchecked Sendable {
    static let recorded = TimerWireRequests()
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        var captured = request
        // URLSession may promote an in-memory body to a stream before invoking URLProtocol.
        if captured.httpBody == nil, let stream = captured.httpBodyStream {
            stream.open(); defer { stream.close() }
            var bytes = Data(), buffer = [UInt8](repeating: 0, count: 4096)
            while true {
                let count = stream.read(&buffer, maxLength: buffer.count)
                if count <= 0 { break }
                bytes.append(contentsOf: buffer.prefix(count))
            }
            captured.httpBody = bytes
        }
        Self.recorded.append(captured)
        let payload: String
        switch request.url?.lastPathComponent {
        case "history": payload = #"{"sessions":[],"nextCursor":null}"#
        case "session": payload = "{\"session\":" + Self.sessionJSON + "}"
        default: payload = #"{"serverNow":"2026-10-27T00:00:00.000Z","heartbeatSeconds":10,"leaseSeconds":35,"active":null,"sessions":[]}"#
        }
        let data = Data(payload.utf8)
        let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
    static let sessionJSON = #"{"id":"11111111-1111-4111-8111-111111111111","project":"work","itemId":"22222222-2222-4222-8222-222222222222","title":"Old project","deviceId":"device","startedAt":"2026-10-26T00:00:00.000Z","endedAt":"2026-10-26T00:01:00.000Z","lastHeartbeatAt":"2026-10-26T00:01:00.000Z","status":"stopped","stopReason":"manual","segments":[{"start":"2026-10-26T00:00:00.000Z","end":"2026-10-26T00:01:00.000Z"}],"revision":3}"#
}

@Suite(.serialized) @MainActor struct ProjectTimerWireTests {
    @Test func everyActionUsesItsRouteAndOmitsActionAndAbsentOptionals() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [TimerWireProtocol.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel(); _ = TimerWireProtocol.recorded.take() }
        let api = BtdAPIClient(configuration: try BtdSession(server: URL(string: "http://127.0.0.1:1")!, account: "synthetic"),
                               token: "synthetic-wire-token", session: session)
        let at = Date(timeIntervalSince1970: 1_800_000_000)
        let requests: [ProjectTimerMutation] = [
            .init(action: .start, deviceId: "device", project: "work", title: "Capture"),
            .init(action: .pause, deviceId: "device", sessionId: "session"),
            .init(action: .resume, deviceId: "device", sessionId: "session"),
            .init(action: .stop, deviceId: "device", sessionId: "session"),
            .init(action: .edit, sessionId: "session", expectedRevision: 3, segments: [.init(start: at, end: at.addingTimeInterval(10))]),
            .init(action: .split, sessionId: "session", expectedRevision: 4, at: at),
            .init(action: .delete, sessionId: "session", expectedRevision: 5),
        ]
        for mutation in requests {
            _ = try await api.timerMutation(mutation)
            let request = try #require(TimerWireProtocol.recorded.take().only)
            #expect(request.url?.path == "/api/v1/btd/timer/\(mutation.action.rawValue)")
            #expect(request.httpMethod == "POST")
            #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
            let body = try BtdJSON.decoder().decode([String: JSONValue].self, from: try #require(request.httpBody))
            #expect(body == (try mutation.body()))
            #expect(body["action"] == nil)
            #expect(body["operationId"] == .string(mutation.operationId))
            #expect(body.values.allSatisfy { $0 != .null })
            if mutation.action == .start {
                #expect(Set(body.keys) == ["operationId", "deviceId", "project", "title"])
                #expect(body["project"] == .string("work") && body["title"] == .string("Capture"))
            }
            if mutation.action == .edit {
                #expect(body["project"] == nil && body["itemId"] == nil)
                #expect(body["segments"] == .array([.object(["start": .string(BtdJSON.instant(at)), "end": .string(BtdJSON.instant(at.addingTimeInterval(10)))])]))
            }
        }
        _ = try await api.timerState()
        let read = try #require(TimerWireProtocol.recorded.take().only)
        #expect(read.url?.path == "/api/v1/btd/timer/state")
        #expect(read.httpMethod == "GET" && read.httpBody == nil)
        _ = try await api.timerHeartbeat(sessionId: "session", deviceId: "device")
        let heartbeat = try #require(TimerWireProtocol.recorded.take().only)
        #expect(heartbeat.url?.path == "/api/v1/btd/timer/heartbeat")
        #expect(heartbeat.httpMethod == "POST")
        #expect(try BtdJSON.decoder().decode([String: JSONValue].self, from: #require(heartbeat.httpBody)) == ["sessionId": .string("session"), "deviceId": .string("device")])
    }
    @Test func historyAndSessionGETEncodeOpaqueQueryValuesAndDecodeEnvelopes() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [TimerWireProtocol.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel(); _ = TimerWireProtocol.recorded.take() }
        let api = BtdAPIClient(configuration: try BtdSession(server: URL(string: "http://127.0.0.1:1/prefix")!, account: "synthetic"),
                               token: "synthetic-wire-token", session: session)
        let opaque = "opaque:+/=&?#% 雪"
        _ = try await api.timerHistory(cursor: opaque)
        let history = try #require(TimerWireProtocol.recorded.take().only)
        #expect(history.url?.path == "/prefix/api/v1/btd/timer/history")
        #expect(history.httpMethod == "GET" && history.httpBody == nil)
        #expect(history.value(forHTTPHeaderField: "Authorization") == "Bearer synthetic-wire-token")
        let historyURL = try #require(history.url)
        let historyQuery = try #require(URLComponents(url: historyURL, resolvingAgainstBaseURL: false))
        #expect(historyQuery.queryItems == [URLQueryItem(name: "cursor", value: opaque)])
        #expect(historyQuery.fragment == nil)
        _ = try await api.timerHistory(cursor: nil)
        let first = try #require(TimerWireProtocol.recorded.take().only)
        #expect(first.url?.query == nil)
        let record = try await api.timerSession(id: opaque)
        #expect(record.title == "Old project" && record.project == "work" && record.revision == 3)
        let lookup = try #require(TimerWireProtocol.recorded.take().only)
        #expect(lookup.url?.path == "/prefix/api/v1/btd/timer/session")
        #expect(lookup.httpMethod == "GET" && lookup.httpBody == nil)
        let lookupURL = try #require(lookup.url)
        let lookupQuery = try #require(URLComponents(url: lookupURL, resolvingAgainstBaseURL: false))
        #expect(lookupQuery.queryItems == [URLQueryItem(name: "id", value: opaque)])
        #expect(lookupQuery.fragment == nil)
    }

    @Test func mutationStateAffectedRecordsAreOptionalOnWireAndRoundTrip() throws {
        let base = #"{"serverNow":"2026-10-27T00:00:00.000Z","heartbeatSeconds":10,"leaseSeconds":35,"active":null,"sessions":[]"#
        let legacy = try BtdJSON.decoder().decode(ProjectTimerState.self, from: Data((base + "}").utf8))
        #expect(legacy.affectedSessions == nil)
        let null = try BtdJSON.decoder().decode(ProjectTimerState.self, from: Data((base + ",\"affectedSessions\":null}").utf8))
        #expect(null.affectedSessions == nil)
        let reply = try BtdJSON.decoder().decode(ProjectTimerState.self, from: Data((base + ",\"affectedSessions\":[" + TimerWireProtocol.sessionJSON + "]}").utf8))
        #expect(reply.sessions.isEmpty && reply.affectedSessions?.count == 1)
        #expect(reply.affectedSessions?.first?.status == .stopped)
        #expect(try BtdJSON.decoder().decode(ProjectTimerState.self, from: BtdJSON.encoder().encode(reply)) == reply)
    }

}

private extension Array {
    var only: Element? { count == 1 ? first : nil }
}
