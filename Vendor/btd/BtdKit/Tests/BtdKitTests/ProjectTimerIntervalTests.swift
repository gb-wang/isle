import Foundation
import Testing
@testable import BtdKit

struct ProjectTimerIntervalTests {
    let origin = Date(timeIntervalSince1970: 1000)
    func interval(_ start: TimeInterval, _ end: TimeInterval) -> ProjectTimerSegment {
        .init(start: origin.addingTimeInterval(start), end: origin.addingTimeInterval(end))
    }
    func session() -> ProjectTimerSession {
        .init(id: UUID().uuidString, project: "work", title: "Synthetic work", deviceId: "demo",
              startedAt: origin, endedAt: origin.addingTimeInterval(120), status: .stopped,
              lastHeartbeatAt: origin.addingTimeInterval(120), segments: [interval(0, 60), interval(90, 120)], revision: 1)
    }
    @Test func awayCrossingPauseDoesNotReintroduceBreakTime() {
        let original = session()
        #expect(original.excluding([interval(30, 105)]) == [interval(0, 30), interval(105, 120)])
        #expect(original.segments == [interval(0, 60), interval(90, 120)])
    }
    @Test func overlappingAwayRangesAreOnlyRemovedOnce() {
        #expect(session().excluding([interval(15, 45), interval(30, 100)]) == [interval(0, 15), interval(100, 120)])
    }
    @Test func boundaryAndDisjointRangesDoNotChangeSavedWork() {
        #expect(session().excluding([interval(-20, 0), interval(60, 90), interval(120, 140)]).count == 2)
        #expect(session().excluding([interval(-20, 140)]).isEmpty)
    }
}
