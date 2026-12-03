// Shared wire helpers: errors, JSON dates and loosely typed JSON values.
import Foundation

public enum BtdError: Error, LocalizedError, Equatable, Sendable {
    case invalidTask, unauthorized, forbidden, incompatibleProtocol, insecureServer
    case server(Int), invalidResponse, rejected(String)
    public var errorDescription: String? {
        switch self {
        case .invalidTask: "Check the title and the dates."
        case .unauthorized: "Sign in again."
        case .forbidden: "This token lacks the permission this needs."
        case .incompatibleProtocol: "This server is older than this app. Update the server."
        case .insecureServer: "Use HTTPS, or HTTP on localhost for development."
        case .server(let status): "The server returned HTTP \(status)."
        case .invalidResponse: "The server sent an invalid response."
        case .rejected(let message): message
        }
    }
}

public enum BtdJSON {
    public static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            try container.encode(instant(date))
        }
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }
    public static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let value = try container.decode(String.self)
            guard let date = date(value) else { throw DecodingError.dataCorruptedError(in: container, debugDescription: "Invalid ISO instant") }
            return date
        }
        return decoder
    }
    public static func instant(_ date: Date) -> String {
        // Round once to wire milliseconds. FormatStyle can truncate a floating point
        // fraction and lose another millisecond on each encode/decode round trip.
        let milliseconds = Int64((date.timeIntervalSince1970 * 1000).rounded())
        let seconds = Int64(floor(Double(milliseconds) / 1000))
        let fraction = milliseconds - seconds * 1000
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        let whole = formatter.string(from: Date(timeIntervalSince1970: Double(seconds)))
        return String(whole.dropLast()) + String(format: ".%03dZ", fraction)
    }
    private static let instants = InstantParser()
    public static func date(_ value: String) -> Date? { instants.date(value) }
}

/// Building a formatter costs far more than parsing with one, and the calendar
/// parses every event's dates. Decoding runs on many threads, and Foundation does
/// not promise this formatter may be shared, so the lock serializes its use.
private final class InstantParser: @unchecked Sendable {
    private let lock = NSLock()
    private let fractional = ISO8601DateFormatter()
    private let whole = ISO8601DateFormatter()
    init() {
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        whole.formatOptions = [.withInternetDateTime]
    }
    func date(_ value: String) -> Date? {
        lock.withLock { fractional.date(from: value) ?? whole.date(from: value) }
    }
}

public enum JSONValue: Codable, Equatable, Sendable {
    case string(String), number(Double), bool(Bool), array([JSONValue]), object([String: JSONValue]), null
    public init(from decoder: any Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let b = try? c.decode(Bool.self) { self = .bool(b) }
        else if let n = try? c.decode(Double.self) { self = .number(n) }
        else if let s = try? c.decode(String.self) { self = .string(s) }
        else if let a = try? c.decode([JSONValue].self) { self = .array(a) }
        else { self = .object(try c.decode([String: JSONValue].self)) }
    }
    public func encode(to encoder: any Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .string(let s): try c.encode(s)
        case .number(let n): try c.encode(n)
        case .bool(let b): try c.encode(b)
        case .array(let a): try c.encode(a)
        case .object(let o): try c.encode(o)
        case .null: try c.encodeNil()
        }
    }
    public static func object<T: Encodable>(_ value: T) throws -> [String: JSONValue] {
        try BtdJSON.decoder().decode([String: JSONValue].self, from: BtdJSON.encoder().encode(value))
    }
}

extension DayKey {
    /// A real calendar day written as "2026-10-12".
    public static func valid(_ key: String) -> Bool {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        guard key.count == 10, key.utf8.allSatisfy({ $0 == 45 || (48...57).contains($0) }),
              let date = DayKey.date(from: key, calendar: calendar) else { return false }
        return DayKey.string(for: date, calendar: calendar) == key
    }

    /// The label a day carries beside a work item: Today, Tomorrow, Fri, Oct 2.
    public static func label(_ key: String, now: Date = .now, calendar: Calendar = .current) -> String {
        guard let date = DayKey.date(from: key, calendar: calendar) else { return key }
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: date).day ?? 0
        if days == 0 { return "Today" }
        if days == 1 { return "Tomorrow" }
        if days == -1 { return "Yesterday" }
        if days > 1, days < 7 { return date.formatted(.dateTime.weekday(.abbreviated)) }
        let sameYear = calendar.component(.year, from: date) == calendar.component(.year, from: now)
        return date.formatted(sameYear ? .dateTime.month(.abbreviated).day() : .dateTime.month(.abbreviated).day().year())
    }
}
