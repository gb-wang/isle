import AppKit
import BtdKit
import Observation
import OSLog

/// btd's REST API for what BtdKit doesn't cover: mail and the one search over work items,
/// events and mail. Same server and token as the calendar.
nonisolated struct BtdHTTP: Sendable {
    let server: URL
    let token: String

    enum Failure: Error, LocalizedError {
        case unauthorized, forbidden, server(Int), invalid

        var errorDescription: String? {
            switch self {
            case .unauthorized: "btd didn't accept the token."
            case .forbidden: "The token isn't allowed to do that."
            case .server(let code): "btd answered \(code)."
            case .invalid: "btd's answer couldn't be read."
            }
        }
    }

    func get<T: Decodable>(_ path: String, query: [URLQueryItem] = []) async throws -> T {
        try await send(request(path, query: query))
    }

    func post<T: Decodable>(_ path: String, body: [String: any Sendable]) async throws -> T {
        var request = try request(path)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        return try await send(request)
    }

    private func request(_ path: String, query: [URLQueryItem] = []) throws -> URLRequest {
        guard var components = URLComponents(url: server.appendingPathComponent("api/v1/" + path), resolvingAgainstBaseURL: false) else {
            throw Failure.invalid
        }
        if !query.isEmpty { components.queryItems = query }
        guard let url = components.url else { throw Failure.invalid }
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("mac", forHTTPHeaderField: "X-Btd-Platform")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        return request
    }

    private func send<T: Decodable>(_ request: URLRequest) async throws -> T {
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw Failure.invalid }
        switch http.statusCode {
        case 200...299: break
        case 401: throw Failure.unauthorized
        case 403: throw Failure.forbidden
        default: throw Failure.server(http.statusCode)
        }
        do { return try JSONDecoder().decode(T.self, from: data) } catch { throw Failure.invalid }
    }
}

// MARK: Shapes of btd's answers (shared/lib/mail.ts, server/src/search.ts)

nonisolated struct MailAddress: Codable, Hashable, Sendable {
    var name: String?
    var email: String
    var display: String { (name?.isEmpty == false ? name : nil) ?? email }
}

nonisolated struct MailRow: Codable, Hashable, Sendable, Identifiable {
    var id: String
    var from: MailAddress
    var subject: String
    var snippet: String
    /// ISO time of the newest message.
    var time: String
    var count: Int
    var unread: Bool
    var pinned: Bool
    var starred: Bool
    var kind: String

    var date: Date? { MailRow.parse(time) }

    private static func parse(_ text: String) -> Date? {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fractional.date(from: text) ?? ISO8601DateFormatter().date(from: text)
    }
}

nonisolated struct MailInbox: Codable, Sendable {
    var pinned: [MailRow]
    var people: [MailRow]
    var newsletters: [MailRow]
    var notifications: [MailRow]

    /// Pinned senders, then people, newsletters and notifications, as btd's inbox lists them.
    var all: [MailRow] { pinned + people + newsletters + notifications }
}

nonisolated struct MailStatus: Codable, Sendable {
    var connected: Bool
    var email: String?
    var unread: Int?
}

nonisolated struct BtdSearchResult: Codable, Hashable, Sendable, Identifiable {
    enum Kind: String, Codable, Sendable { case workItem = "work_item", event, mail }
    var kind: Kind
    /// The item key (BTD-12), calendarId/eventId, or the mail thread id.
    var ref: String
    var title: String
    var snippet: String
    var day: String?
    var id: String { kind.rawValue + ":" + ref }
}

nonisolated private struct SearchAnswer: Codable, Sendable { var results: [BtdSearchResult] }
nonisolated private struct OK: Codable, Sendable {}

/// btd's copy of the Gmail inbox, kept fresh for the launcher: read every two minutes
/// and after the Mac wakes, kept on disk so it shows offline. Done archives in Gmail.
@Observable
final class BtdMail {
    enum Access: Equatable { case unknown, allowed, notAllowed, gmailNotConnected }

    private(set) var inbox: [MailRow] = []
    private(set) var unread = 0
    private(set) var email: String?
    private(set) var access = Access.unknown
    private(set) var refreshedAt: Date?
    var error: String?

    @ObservationIgnored private let calendar: BtdCalendar
    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private var wakeObserver: NSObjectProtocol?
    @ObservationIgnored private let log = Logger(subsystem: "com.gbwang.isle", category: "mail")

    init(calendar: BtdCalendar) {
        self.calendar = calendar
        if let saved = try? Data(contentsOf: Self.cacheURL), let rows = try? JSONDecoder().decode([MailRow].self, from: saved) {
            inbox = rows
            unread = rows.count { $0.unread }
        }
    }

    var http: BtdHTTP? { calendar.http }
    var isAvailable: Bool { http != nil && access != .notAllowed }

    private static var cacheURL: URL {
        let id = Bundle.main.bundleIdentifier ?? "com.gbwang.isle"
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(id).appendingPathComponent("btd").appendingPathComponent("mail-inbox.json")
    }

    func start() {
        loop?.cancel()
        loop = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refresh(force: true)
                try? await Task.sleep(for: .seconds(120))
            }
        }
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { _ = Task { await self?.refresh(force: true) } }
        }
    }

    func stop() {
        loop?.cancel()
        loop = nil
    }

    /// Within 30 seconds of the last read it does nothing unless `force`d.
    func refresh(force: Bool = false) async {
        guard let http else {
            if !inbox.isEmpty { clear() }
            return
        }
        if !force, let refreshedAt, Date.now.timeIntervalSince(refreshedAt) < 30 { return }
        refreshedAt = .now
        do {
            let status: MailStatus = try await http.get("mail/status")
            email = status.email
            guard status.connected else {
                access = .gmailNotConnected
                return
            }
            let answer: MailInbox = try await http.get("mail/inbox")
            access = .allowed
            inbox = answer.all
            unread = status.unread ?? answer.all.count { $0.unread }
            error = nil
            save()
        } catch BtdHTTP.Failure.forbidden {
            access = .notAllowed
            clear()
        } catch {
            self.error = error.localizedDescription
            log.error("mail refresh failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func clear() {
        inbox = []
        unread = 0
        try? FileManager.default.removeItem(at: Self.cacheURL)
    }

    private func save() {
        let url = Self.cacheURL
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(inbox).write(to: url, options: .atomic)
    }

    /// Archives the thread in Gmail (btd's "done"); it leaves the list at once and comes back if btd refuses.
    func done(_ row: MailRow) async {
        guard let http else { return }
        let before = inbox
        inbox.removeAll { $0.id == row.id }
        if row.unread { unread = max(0, unread - 1) }
        do {
            let _: OK = try await http.post("mail/archive", body: ["id": row.id])
            save()
        } catch {
            inbox = before
            if row.unread { unread += 1 }
            self.error = Self.writeError(error)
        }
    }

    func setRead(_ row: MailRow, _ read: Bool) async {
        guard let http, let index = inbox.firstIndex(where: { $0.id == row.id }), inbox[index].unread == read else { return }
        inbox[index].unread = !read
        unread = max(0, unread + (read ? -1 : 1))
        do {
            let _: OK = try await http.post("mail/read", body: ["id": row.id, "read": read])
            save()
        } catch {
            if let again = inbox.firstIndex(where: { $0.id == row.id }) { inbox[again].unread = read }
            unread = max(0, unread + (read ? 1 : -1))
            self.error = Self.writeError(error)
        }
    }

    private static func writeError(_ error: any Error) -> String {
        if case BtdHTTP.Failure.forbidden = error { return "Changing mail needs a token with Mail › write." }
        if case BtdHTTP.Failure.server(409) = error { return "Reconnect Gmail in btd to allow changes." }
        return error.localizedDescription
    }

    /// btd's web page for a thread.
    func webURL(for row: MailRow) -> URL? { calendar.webURL(hash: "mail/" + row.id) }

    // MARK: Search

    /// One search over work items, events and mail, as far as the token may read each.
    func search(_ query: String, limit: Int = 12) async throws -> [BtdSearchResult] {
        guard let http else { return [] }
        let answer: SearchAnswer = try await http.get("search", query: [
            URLQueryItem(name: "q", value: query), URLQueryItem(name: "limit", value: String(limit)),
        ])
        return answer.results
    }
}
