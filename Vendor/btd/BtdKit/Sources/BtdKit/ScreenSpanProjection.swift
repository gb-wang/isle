import Foundation

extension ScreenSpan {
    /// The parts of `span` that no span in `others` covers.
    static func subtracting(_ others: [ScreenSpan], from span: ScreenSpan) -> [ScreenSpan] {
        var parts: [ScreenSpan] = [], cursor = span.start
        for other in others.sorted(by: { $0.start < $1.start }) where other.end > cursor && other.start < span.end {
            if other.start > cursor { var part = span; part.start = cursor; part.end = other.start; parts.append(part) }
            cursor = max(cursor, other.end)
        }
        if span.end > cursor { var part = span; part.start = cursor; parts.append(part) }
        return parts
    }
    /// See the screen-time projection contract in docs/PRODUCT.md.
    static func projected(_ spans: [ActivitySpan], from lowerBound: Double, to upperBound: Double) -> [ScreenSpan] {
        let ordered = spans.enumerated().map { index, span in
            var value = ScreenSpan(span)
            if value.start.isFinite && value.end.isFinite {
                value.start = max(value.start, lowerBound)
                value.end = min(value.end, upperBound)
            }
            return (index: index, span: value)
        }.sorted { lhs, rhs in
            if !lhs.span.start.isFinite || !rhs.span.start.isFinite {
                if lhs.span.start.isFinite != rhs.span.start.isFinite { return lhs.span.start.isFinite }
                return lhs.index < rhs.index
            }
            return lhs.span.start == rhs.span.start ? lhs.index < rhs.index : lhs.span.start < rhs.span.start
        }
        var normalized: [ScreenSpan] = []
        var coveredUntil = lowerBound
        for item in ordered {
            var span = item.span
            guard span.start.isFinite && span.end.isFinite else {
                normalized.append(span)
                continue
            }
            span.start = max(span.start, coveredUntil)
            guard span.end > span.start else { continue }
            normalized.append(span)
            coveredUntil = span.end
        }
        return normalized
    }
}
