import Foundation

public extension ProjectTimerSession {
    /// Subtract confirmed away ranges from saved work without modifying raw activity.
    func excluding(_ away: [ProjectTimerSegment]) -> [ProjectTimerSegment] {
        var result = segments
        for interval in away {
            guard let awayEnd = interval.end, awayEnd > interval.start else { continue }
            result = result.flatMap { segment -> [ProjectTimerSegment] in
                guard let end = segment.end, awayEnd > segment.start, interval.start < end else { return [segment] }
                var pieces: [ProjectTimerSegment] = []
                if interval.start > segment.start { pieces.append(.init(start: segment.start, end: min(end, interval.start))) }
                if awayEnd < end { pieces.append(.init(start: max(segment.start, awayEnd), end: end)) }
                return pieces
            }
        }
        return result
    }
}
