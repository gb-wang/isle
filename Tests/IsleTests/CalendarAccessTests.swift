import BtdKit
import Foundation
import Testing

/// A synthetic btd for one token: work items and screen time may be read, the calendar is
/// refused (403, as btd answers a token without calendar:read), and the brief fails.
private nonisolated final class ScopedServer: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let path = request.url?.path ?? ""
        let (status, body): (Int, String) =
            if request.value(forHTTPHeaderField: "Authorization") != "Bearer synthetic-token" { (401, #"{"error":"Unauthorized"}"#) }
            else if path.hasSuffix("plane/items") { (200, #"{"connected":true,"projects":[],"items":[]}"#) }
            else if path.hasSuffix("calendar/events") { (403, #"{"error":"This token lacks calendar:read"}"#) }
            else if path.hasSuffix("screen-time/overview") { (200, #"{"days":[]}"#) }
            else { (500, #"{"error":"Synthetic failure"}"#) }
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1",
                                       headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

@Suite("What a token may read")
struct CalendarAccessTests {
    private func client(token: String) throws -> BtdAPIClient {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [ScopedServer.self]
        let session = try BtdSession(server: URL(string: "https://btd.example")!, account: "synthetic")
        return BtdAPIClient(configuration: session, token: token, session: URLSession(configuration: configuration))
    }

    @Test("each part is readable, refused, or unknown when btd couldn't answer")
    func parts() async throws {
        let access = await CalendarAccess.check(try client(token: "synthetic-token"), today: "2026-11-10")
        #expect(access[.workItems] == .some(true))
        #expect(access[.screenTime] == .some(true))
        #expect(access[.events] == .some(false))
        #expect(access[.weather] == .some(nil))
    }

    @Test("a token btd doesn't know reads nothing")
    func unknownToken() async throws {
        let access = await CalendarAccess.check(try client(token: "wrong"), today: "2026-11-10")
        #expect(CalendarPart.allCases.allSatisfy { access[$0] == .some(nil) })
    }

    @Test("each part names the scope it needs")
    func scopes() {
        #expect(CalendarPart.allCases.map(\.scope) == ["tasks:read", "calendar:read", "brief:read", "screentime:read"])
    }
}
