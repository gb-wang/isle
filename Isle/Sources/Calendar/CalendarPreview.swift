#if DEBUG
import BtdKit
import Foundation

/// A synthetic week around today, for UI tests and screenshots (`--preview-calendar`).
/// Nothing in it comes from an account.
enum CalendarPreview {
    static func make(now: Date = .now) -> BtdCalendar {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: now)
        func day(_ offset: Int) -> Date { calendar.date(byAdding: .day, value: offset, to: today)! }
        func key(_ offset: Int) -> String { DayKey.string(for: day(offset)) }
        func at(_ offset: Int, _ hour: Int, _ minute: Int = 0) -> String {
            BtdJSON.instant(calendar.date(bySettingHour: hour, minute: minute, second: 0, of: day(offset))!)
        }
        func timed(_ id: String, _ calendarId: String, _ title: String, _ offset: Int, _ start: (Int, Int), _ end: (Int, Int),
                   location: String? = nil, meeting: String? = nil) -> CalendarEvent {
            CalendarEvent(id: id, calendarId: calendarId, title: title, start: at(offset, start.0, start.1), end: at(offset, end.0, end.1),
                          allDay: false, location: location, link: "https://calendar.google.com/", meeting: meeting)
        }
        let events = [
            CalendarEvent(id: "holiday", calendarId: "personal", title: "Synthetic holiday", start: key(1), end: key(2), allDay: true),
            CalendarEvent(id: "trip", calendarId: "personal", title: "Conference trip", start: key(3), end: key(5), allDay: true),
            timed("gym", "personal", "Gym", -1, (7, 0), (8, 0)),
            timed("review", "work", "Design review", 0, (10, 0), (11, 0), location: "Room 4B"),
            timed("lunch", "personal", "Lunch with Sam", 0, (12, 30), (13, 30), location: "Café"),
            timed("sync", "work", "Team sync", 0, (15, 0), (15, 30), meeting: "https://meet.google.com/abc-defg-hij"),
            timed("class", "school", "Writing seminar", 0, (19, 0), (20, 0), location: "Hall 302"),
            timed("planning", "work", "Planning", 1, (9, 0), (10, 0)),
            timed("interview", "work", "Interview", 1, (9, 30), (10, 30)),
            timed("dentist", "personal", "Dentist", 2, (16, 0), (17, 0)),
            timed("lecture", "school", "Lecture", -2, (11, 0), (12, 15)),
        ]
        let sources = [
            CalendarSource(id: "personal", name: "Personal", color: "#4f9d8f"),
            CalendarSource(id: "work", name: "Work", color: "#7986cb"),
            CalendarSource(id: "school", name: "School", color: "#a4bd6a"),
        ]
        let weather = [("sun", "Sunny"), ("partly", "Partly sunny"), ("cloud", "Cloudy"), ("rain", "Light rain"),
                       ("partly", "Partly sunny"), ("sun", "Sunny"), ("fog", "Morning fog")]
        let briefDays = (-3...3).map { offset in
            BriefDay(date: key(offset), forecast: offset > 0, mood: nil,
                     weather: .init(glyph: weather[offset + 3].0, high: 58 + offset, low: 44, headline: weather[offset + 3].1), alerts: 0)
        }
        let screen = [key(0): summary(["research": 6060, "leisure": 3180, "other": 2520, "code": 1800, "communication": 900])]
        let events_ = CalendarModel(preview: events, sources: sources, briefDays: briefDays, screen: screen, scores: [key(-1): 72])

        let states = [
            PlaneState(id: "backlog", name: "Backlog", group: .backlog, isDefault: true, sequence: 1),
            PlaneState(id: "todo", name: "Todo", group: .unstarted, sequence: 2),
            PlaneState(id: "doing", name: "In Progress", group: .started, sequence: 3),
            PlaneState(id: "done", name: "Done", group: .completed, color: "#46a758", sequence: 4),
        ]
        func state(_ id: String) -> PlaneState? { states.first { $0.id == id } }
        let project = PlaneProject(id: "p", identifier: "SYN", name: "Synthetic", states: states)
        let items = [
            PlaneItem(id: "1", projectId: "p", identifier: "SYN-1", title: "Fix the login bug", state: state("todo"), priority: .urgent, due: key(0)),
            PlaneItem(id: "2", projectId: "p", identifier: "SYN-2", title: "Write the weekly update", state: state("doing"), priority: .high, due: key(0)),
            PlaneItem(id: "3", projectId: "p", identifier: "SYN-3", title: "Send the invoice", state: state("todo"), priority: .medium, due: key(-2)),
            PlaneItem(id: "4", projectId: "p", identifier: "SYN-4", title: "Read chapter 4", state: state("backlog"), due: key(1)),
            PlaneItem(id: "5", projectId: "p", identifier: "SYN-5", title: "Calc problem set", state: state("todo"), priority: .high, due: key(4)),
            PlaneItem(id: "6", projectId: "p", identifier: "SYN-6", title: "Send the slides", state: state("done"), due: key(0),
                      completedAt: now.addingTimeInterval(-2 * 3600)),
            PlaneItem(id: "7", projectId: "p", identifier: "SYN-7", title: "Book flights", state: state("done"), due: key(-1),
                      completedAt: now.addingTimeInterval(-5 * 3600)),
        ]
        let plane = PlaneModel(transport: SyntheticPlane(items: items, projects: [project]), directory: nil)
        return BtdCalendar(plane: plane, events: events_, accountName: "Synthetic owner")
    }

    private static func summary(_ categories: [String: Double]) -> ScreenSummary {
        let total = categories.values.reduce(0, +)
        let json = #"{"total":\#(total),"spanCount":0,"categories":{\#(categories.map { "\"\($0.key)\":\($0.value)" }.joined(separator: ","))},"hourly":[],"apps":[],"domains":[],"switches":0}"#
        return try! BtdJSON.decoder().decode(ScreenSummary.self, from: Data(json.utf8))
    }
}

/// Work items in memory: the ring marks them done and reopens them, as btd's server does.
final class SyntheticPlane: PlaneTransport {
    private var items: [PlaneItem]
    private let projects: [PlaneProject]

    init(items: [PlaneItem], projects: [PlaneProject]) {
        self.items = items
        self.projects = projects
    }

    func planeItems() async throws -> PlaneFeed {
        PlaneFeed(connected: true, projects: projects, items: items.filter(\.isOpen))
    }

    func planeItems(from: String, to: String) async throws -> PlaneFeed {
        PlaneFeed(connected: true, projects: projects, items: items.filter { item in
            [item.due, item.start, item.finishedDay()].contains { $0.map { from <= $0 && $0 <= to } ?? false }
        })
    }

    func createPlaneItem(projectId: String, title: String, due: String?, priority: PlanePriority?) async throws -> PlaneItem {
        let item = PlaneItem(id: UUID().uuidString, projectId: projectId, identifier: "SYN-\(items.count + 1)", title: title,
                             state: projects.first?.states.first, priority: priority ?? .none, due: due)
        items.append(item)
        return item
    }

    func updatePlaneItem(id: String, _ patch: PlaneItemPatch) async throws -> PlaneItem {
        guard let index = items.firstIndex(where: { $0.id == id }) else { throw BtdError.server(404) }
        let states = projects.first { $0.id == items[index].projectId }?.states ?? []
        if let done = patch.done {
            items[index].state = done ? states.first { $0.group == .completed } : states.first { $0.isDefault == true }
            items[index].completedAt = done ? .now : nil
        }
        if let title = patch.title { items[index].title = title }
        return items[index]
    }
}
#endif
