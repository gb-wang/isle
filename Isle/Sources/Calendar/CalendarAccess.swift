import BtdKit
import Foundation

/// What a btd token may read for the calendar, each part behind its own scope.
nonisolated enum CalendarPart: String, CaseIterable, Identifiable, Codable, Sendable {
    case workItems, events, weather, screenTime

    var id: Self { self }

    var title: String {
        switch self {
        case .workItems: "Work items"
        case .events: "Calendar events"
        case .weather: "Weather"
        case .screenTime: "Screen time"
        }
    }

    var scope: String {
        switch self {
        case .workItems: "tasks:read"
        case .events: "calendar:read"
        case .weather: "brief:read"
        case .screenTime: "screentime:read"
        }
    }
}

nonisolated enum CalendarAccess {
    /// Whether a token may read each part: true, false when btd refuses it (403), nil
    /// when it couldn't be asked. btd doesn't tell a token its own scopes, so this asks
    /// each part for today.
    static func check(_ api: BtdAPIClient, today: String = DayKey.string(for: .now)) async -> [CalendarPart: Bool?] {
        async let items = ask { _ = try await api.planeItems(from: today, to: today) }
        async let events = ask { _ = try await api.calendarEvents(from: today, to: today) }
        async let weather = ask { _ = try await api.briefDays(from: today, to: today) }
        async let screen = ask { _ = try await api.screenTimeOverview(from: today, to: today) }
        return [.workItems: await items, .events: await events, .weather: await weather, .screenTime: await screen]
    }

    private static func ask(_ read: () async throws -> Void) async -> Bool? {
        do {
            try await read()
            return true
        } catch BtdError.forbidden {
            return false
        } catch {
            return nil
        }
    }
}
