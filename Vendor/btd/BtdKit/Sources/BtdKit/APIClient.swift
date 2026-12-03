import Foundation
import Security
import CryptoKit

public struct BtdSession: Codable, Equatable, Sendable {
    public var server: URL
    public var account: String
    public init(server: URL, account: String) throws {
        guard let components = URLComponents(url: server, resolvingAgainstBaseURL: false),
              let host = components.host, components.user == nil, components.password == nil,
              components.query == nil, components.fragment == nil,
              components.scheme == "https" || (components.scheme == "http" && ServerAddress.isLoopback(host: host)),
              !account.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw BtdError.insecureServer }
        self.server = server; self.account = account.trimmingCharacters(in: .whitespacesAndNewlines)
    }
    public var key: String {
        SHA256.hash(data: Data((server.absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/")) + "|" + account).utf8))
            .map { String(format: "%02x", $0) }.joined()
    }
}

public enum TokenKeychain {
    private static let service = "me.gbwang.btd"
    private static let interactionLock = NSLock()
    private static func query(_ key: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: key]
    }
    public static func save(_ token: String, for session: BtdSession) throws {
        interactionLock.lock(); defer { interactionLock.unlock() }
        let base = query(session.key)
        let values: [String: Any] = [kSecValueData as String: Data(token.utf8), kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
        let result = SecItemUpdate(base as CFDictionary, values as CFDictionary)
        if result == errSecItemNotFound {
            let status = SecItemAdd(base.merging(values, uniquingKeysWith: { _, new in new }) as CFDictionary, nil)
            guard status == errSecSuccess else { throw BtdError.rejected("Keychain could not save the token (\(status)).") }
        } else if result != errSecSuccess { throw BtdError.rejected("Keychain could not update the token (\(result)).") }
    }
    public static func token(for session: BtdSession) -> String? {
        interactionLock.lock(); defer { interactionLock.unlock() }
        #if os(macOS)
        // Legacy login-keychain ACLs ignore the modern query's UI policy.
        // Keep that process-wide policy scoped to this serialized read only.
        var interactionAllowed = DarwinBoolean(false)
        guard SecKeychainGetUserInteractionAllowed(&interactionAllowed) == errSecSuccess,
              SecKeychainSetUserInteractionAllowed(false) == errSecSuccess else { return nil }
        defer { SecKeychainSetUserInteractionAllowed(interactionAllowed.boolValue) }
        #endif
        var q = query(session.key); q[kSecReturnData as String] = true; q[kSecMatchLimit as String] = kSecMatchLimitOne
        // Automatic reads must not freeze the UI waiting for an authentication
        // dialog after a local rebuild changes this binary's Keychain identity.
        // Protected items remain protected; sign in can explicitly save a token.
        q[kSecUseAuthenticationUI as String] = kSecUseAuthenticationUISkip
        var value: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &value) == errSecSuccess, let data = value as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }
    public static func remove(for session: BtdSession) throws {
        interactionLock.lock(); defer { interactionLock.unlock() }
        let status = SecItemDelete(query(session.key) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw BtdError.rejected("Keychain could not remove the token.") }
    }
}

public struct BtdTokenInfo: Codable, Sendable, Identifiable {
    public var id: String
    public var preview: String
    public var name: String?
    /// "session" for a web sign-in, "token" for an access token.
    public var kind: String?
    public var scopes: [String]?
    public var lastUsedAt: Date?
    /// nil never expires.
    public var expiresAt: Date?
    public var current: Bool
}
public struct CreatedBtdToken: Codable, Sendable {
    public var token: String
    public var name: String?
    public var expiresAt: Date?
}
private final class NoRedirects: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

nonisolated public final class BtdAPIClient: Sendable {
    public static var defaultPlatform: String {
        #if os(iOS)
        "ios"
        #else
        "macos"
        #endif
    }
    public struct Account: Codable, Sendable { public var id: Int; public var name: String? }
    public struct Login: Codable, Sendable { public var id: Int; public var name: String; public var token: String }
    public let configuration: BtdSession
    private let token: String
    private let session: URLSession
    private let platform: String
    public init(configuration: BtdSession, token: String, platform: String = BtdAPIClient.defaultPlatform, session: URLSession? = nil) {
        self.configuration = configuration; self.token = token; self.platform = platform
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 25; config.timeoutIntervalForResource = 3600
        self.session = session ?? URLSession(configuration: config, delegate: NoRedirects(), delegateQueue: nil)
    }
    public func account() async throws -> Account { try await request("user/detail") }
    @concurrent public func uploadScreenTime(_ day: ScreenUpload) async throws {
        let body = try JSONValue.object(day)
        let _: [String: JSONValue] = try await request("screen-time/days", body: body)
    }
    public func screenTimeDay(_ date: String) async throws -> ScreenDay {
        guard DayKey.valid(date) else { throw BtdError.invalidTask }
        return try await request("screen-time/day?date=\(date)")
    }
    public func screenTimeOverview(from: String, to: String) async throws -> ScreenOverview {
        guard DayKey.valid(from), DayKey.valid(to) else { throw BtdError.invalidTask }
        return try await request("screen-time/overview?from=\(from)&to=\(to)")
    }
    public func screenTimeReport(_ date: String) async throws -> ScreenReportResponse {
        guard DayKey.valid(date) else { throw BtdError.invalidTask }
        return try await request("screen-time/report?date=\(date)")
    }
    public func rewriteScreenTimeReport(_ date: String) async throws -> ScreenReportResponse {
        guard DayKey.valid(date) else { throw BtdError.invalidTask }
        return try await request("screen-time/report/rewrite", body: ["date": .string(date)])
    }
    public func knownScreenIcons() async throws -> [String] { try await request("screen-time/icons/known") }
    public func uploadScreenIcons(_ icons: [String: String]) async throws {
        let body = Dictionary(uniqueKeysWithValues: icons.map { ($0.key, JSONValue.string($0.value)) })
        let _: [String: Bool] = try await request("screen-time/icons", body: body)
    }
    public func tokens() async throws -> [BtdTokenInfo] { try await request("btd/tokens") }
    /// Apps and scripts sign in with access tokens; the web is where they are usually made.
    public func createToken(name: String, scopes: [String]? = nil, days: Int? = 365) async throws -> CreatedBtdToken {
        var body: [String: JSONValue] = ["name": .string(name), "expiresInDays": days.map { .number(Double($0)) } ?? .null]
        if let scopes { body["scopes"] = .array(scopes.map(JSONValue.string)) }
        return try await request("btd/tokens/create", body: body)
    }
    public func revokeToken(_ id: String) async throws {
        let _: [String: Bool] = try await request("btd/tokens/revoke",body:["id":.string(id)])
    }
    public func dirtyEvents() -> AsyncThrowingStream<Void, any Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let (bytes, response) = try await session.bytes(for: makeRequest("events"))
                    try validate(response)
                    guard (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Type")?.contains("text/event-stream") == true else { throw BtdError.invalidResponse }
                    for try await line in bytes.lines {
                        try Task.checkCancellation()
                        // AsyncLineSequence can omit empty lines. A dirty event is a nudge,
                        // so its event header alone is sufficient; no payload is applied here.
                        if line.hasPrefix("event:"), line.dropFirst(6).trimmingCharacters(in: .whitespaces) == "dirty" {
                            continuation.yield(())
                        }
                    }
                    continuation.finish()
                } catch { continuation.finish(throwing: error) }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
    private func makeRequest(_ path: String, body: [String: JSONValue]? = nil) throws -> URLRequest {
        _ = try BtdSession(server: configuration.server, account: configuration.account)
        let pieces = path.split(separator: "?", maxSplits: 1).map(String.init)
        let url = configuration.server.appendingPathComponent("api/v1/" + pieces[0])
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { throw BtdError.insecureServer }
        if pieces.count == 2 { components.percentEncodedQuery = pieces[1] }
        guard let target = components.url else { throw BtdError.insecureServer }
        var request = URLRequest(url: target)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue(platform, forHTTPHeaderField: "X-Btd-Platform")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let body {
            request.httpMethod = "POST"; request.httpBody = try BtdJSON.encoder().encode(body)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        return request
    }
    @concurrent func get<T: Decodable & Sendable>(_ path: String) async throws -> T { try await request(path) }
    @concurrent func post<T: Decodable & Sendable>(_ path: String, body: [String: JSONValue]) async throws -> T { try await request(path, body: body) }
    @concurrent private func request<T: Decodable & Sendable>(_ path: String, body: [String: JSONValue]? = nil) async throws -> T {
        let (data, response) = try await session.data(for: makeRequest(path, body: body))
        try validate(response)
        do { return try BtdJSON.decoder().decode(T.self, from: data) }
        catch { throw BtdError.invalidResponse }
    }
    private func validate(_ response: URLResponse) throws {
        guard let response = response as? HTTPURLResponse else { throw BtdError.invalidResponse }
        switch response.statusCode {
        case 200...299: break
        case 401: throw BtdError.unauthorized
        case 403: throw BtdError.forbidden
        default: throw BtdError.server(response.statusCode)
        }
    }
}

extension BtdAPIClient: ProjectTimerTransport {
    public func timerState() async throws -> ProjectTimerState {
        try await request("btd/timer/state")
    }
    public func timerHistory(cursor: String? = nil) async throws -> ProjectTimerHistoryPage {
        let query = try cursor.map { "?cursor=" + (try timerQueryValue($0)) } ?? ""
        return try await request("btd/timer/history" + query)
    }
    public func timerSession(id: String) async throws -> ProjectTimerSession {
        struct Reply: Decodable, Sendable { var session: ProjectTimerSession }
        let reply: Reply = try await request("btd/timer/session?id=" + timerQueryValue(id))
        return reply.session
    }
    private func timerQueryValue(_ value: String) throws -> String {
        // Encode the entire opaque value, including &, +, %, # and ?, not query delimiters.
        guard let encoded = value.addingPercentEncoding(withAllowedCharacters: CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")) else {
            throw BtdError.invalidTask
        }
        return encoded
    }
    public func timerMutation(_ mutation: ProjectTimerMutation) async throws -> ProjectTimerState {
        try await request("btd/timer/\(mutation.action.rawValue)", body: mutation.body())
    }
    public func timerHeartbeat(sessionId: String, deviceId: String) async throws -> ProjectTimerState {
        try await request("btd/timer/heartbeat", body: ["sessionId": .string(sessionId), "deviceId": .string(deviceId)])
    }
}
