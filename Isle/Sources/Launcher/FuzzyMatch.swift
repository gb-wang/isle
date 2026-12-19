import Foundation

/// Scores how well a typed query matches a name, for ranking the launcher's rows. Every
/// query character must appear in order; matches at the start of the name and of its words
/// (after a space or punctuation, or at a camel-case or digit boundary) count most, and
/// skipped characters between matches count against it. Case, accents and width are ignored.
nonisolated enum FuzzyMatch {
    static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
    }

    /// nil when the query's characters don't all appear in order.
    static func score(_ query: String, in text: String) -> Double? {
        let q = Array(fold(query).filter { !$0.isWhitespace })
        guard !q.isEmpty else { return 0 }
        let raw = Array(text)
        let t = Array(fold(text))
        // fold can change the length (rare ligatures); fall back to the folded text's own boundaries.
        let original = raw.count == t.count ? raw : t
        guard q.count <= t.count else { return nil }

        func bonus(_ i: Int) -> Double {
            if i == 0 { return 4 }
            let before = original[i - 1], here = original[i]
            if " -_./()[]:".contains(before) { return 3 }
            if before.isLowercase && here.isUppercase { return 3 }
            if before.isLetter && here.isNumber { return 3 }
            return 2
        }

        // best[j][i]: the best score with q[0...j] matched and q[j] at t[i].
        let none = -Double.infinity
        var previous = [Double](repeating: none, count: t.count)
        for i in 0..<t.count where t[i] == q[0] {
            // Characters skipped before the first match cost a little, so earlier is better.
            previous[i] = bonus(i) - Double(i) * 0.2
        }
        // A run of skipped characters costs 1, and each skipped character a little more, so
        // word starts far apart still beat letters run together in the middle of a word.
        for j in 1..<q.count {
            var current = [Double](repeating: none, count: t.count)
            // The best previous[k] for k < i - 1, less what skipping to i costs.
            var skipped = none
            for i in j..<t.count {
                if i >= 2, previous[i - 2] > none {
                    skipped = max(skipped - 0.05, previous[i - 2] - 1.05)
                } else if skipped > none {
                    skipped -= 0.05
                }
                guard t[i] == q[j] else { continue }
                let adjacent = previous[i - 1]
                let best = max(adjacent, skipped)
                if best > none { current[i] = best + bonus(i) }
            }
            previous = current
        }
        let best = previous.max() ?? none
        return best > none ? best : nil
    }

    /// Whether a match is good enough to list: roughly, most characters land on word starts
    /// or run together.
    static func isGood(_ score: Double, queryLength: Int) -> Bool {
        score >= 1.5 * Double(max(queryLength - 2, 0)) + 3
    }

    /// The best good score over a name and its other names (aliases, keywords), or nil.
    static func best(_ query: String, in names: [String]) -> Double? {
        let length = fold(query).filter { !$0.isWhitespace }.count
        var best: Double?
        for (index, name) in names.enumerated() {
            guard var score = score(query, in: name), isGood(score, queryLength: length) else { continue }
            // The main name counts a little more than the others.
            if index > 0 { score -= 0.5 }
            let folded = fold(name), q = fold(query)
            if folded == q { score += 20 } else if folded.hasPrefix(q) { score += 6 }
            best = max(best ?? score, score)
        }
        return best
    }
}
