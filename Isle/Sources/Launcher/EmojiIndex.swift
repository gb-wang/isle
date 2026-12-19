import Foundation
import Observation

struct Emoji: Identifiable, Hashable, Sendable {
    var glyph: String
    var name: String
    var group: String
    /// Whether it takes a skin tone.
    var tones: Bool
    var keywords: [String]
    var id: String { glyph }

    func glyph(tone: Int) -> String {
        guard tones, (1...5).contains(tone), let modifier = Unicode.Scalar(0x1F3FA + tone) else { return glyph }
        let scalars = Array(glyph.unicodeScalars.filter { $0.value != 0xFE0F })
        guard let first = scalars.first else { return glyph }
        // After the first scalar: the hand or person the tone colors.
        var toned = String.UnicodeScalarView()
        toned.append(first)
        toned.append(modifier)
        toned.append(contentsOf: scalars.dropFirst())
        return String(toned)
    }
}

/// The emoji picker's list (Isle/Resources/emoji.txt, made by scripts/make-emoji.py from
/// Unicode's and CLDR's data), searched by name and keywords, with the ones used most first.
@Observable
final class EmojiIndex {
    static let groups: [(id: String, title: String)] = [
        ("smileys", "Smileys & Emotion"), ("people", "People & Body"), ("nature", "Animals & Nature"),
        ("food", "Food & Drink"), ("travel", "Travel & Places"), ("activities", "Activities"),
        ("objects", "Objects"), ("symbols", "Symbols"), ("flags", "Flags"),
    ]

    private(set) var all: [Emoji] = []
    /// 0 for none, 1 to 5 from light to dark.
    var tone: Int {
        didSet { UserDefaults.standard.set(tone, forKey: Self.toneKey) }
    }
    /// How often each emoji was picked, by its glyph without a tone.
    private var uses: [String: Int]
    private var recent: [String]

    private static let toneKey = "launcher.emojiTone"
    private static let usesKey = "launcher.emojiUses"
    private static let recentKey = "launcher.emojiRecent"

    init() {
        let d = UserDefaults.standard
        tone = d.integer(forKey: Self.toneKey)
        uses = d.dictionary(forKey: Self.usesKey) as? [String: Int] ?? [:]
        recent = d.stringArray(forKey: Self.recentKey) ?? []
    }

    /// Reads the list the first time it's needed.
    func load() {
        guard all.isEmpty, let url = Bundle.main.url(forResource: "emoji", withExtension: "txt") else { return }
        load(contentsOf: url)
    }

    func load(contentsOf url: URL) {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return }
        all = text.split(separator: "\n").compactMap { line in
            let parts = line.split(separator: "|", omittingEmptySubsequences: false)
            guard parts.count == 5 else { return nil }
            return Emoji(glyph: String(parts[0]), name: String(parts[1]), group: String(parts[2]),
                         tones: parts[3] == "1", keywords: parts[4].split(separator: ",").map(String.init))
        }
    }

    /// The most recently picked, newest first.
    var recents: [Emoji] {
        let byGlyph = Dictionary(all.map { ($0.glyph, $0) }, uniquingKeysWith: { a, _ in a })
        return recent.compactMap { byGlyph[$0] }
    }

    func search(_ query: String) -> [Emoji] {
        var q = FuzzyMatch.fold(query.trimmingCharacters(in: .whitespaces))
        // :+1: and :smile: as in chat apps.
        if q.count > 2, q.hasPrefix(":"), q.hasSuffix(":") { q = String(q.dropFirst().dropLast()) }
        guard !q.isEmpty else { return all }
        let words = q.split(separator: " ").map(String.init)
        var ranked: [(Emoji, Double)] = []
        for emoji in all {
            let name = FuzzyMatch.fold(emoji.name)
            let nameWords = name.split(whereSeparator: { " :-,".contains($0) }).map(String.init)
            let keywords = emoji.keywords.map(FuzzyMatch.fold)
            var score: Double
            if name == q {
                score = 1000
            } else if nameWords.first == q {
                score = 800
            } else if keywords.contains(q) {
                score = 600
            } else if words.allSatisfy({ w in nameWords.contains { $0.hasPrefix(w) } || keywords.contains { $0.hasPrefix(w) } }) {
                // Every word starts a word of the name or a keyword.
                score = nameWords.first?.hasPrefix(words[0]) == true ? 400 : 300
            } else if words.count == 1, q.count >= 3, keywords.contains(where: { FuzzyMatch.score(q, in: $0) != nil }) {
                score = 100
            } else {
                continue
            }
            // Within a tier, the shorter name: "red heart" before "heart with arrow" isn't
            // guaranteed, but "heart" finds the plain hearts near the top.
            score += Double(min(uses[emoji.glyph] ?? 0, 100)) - Double(name.count) * 0.5
            ranked.append((emoji, score))
        }
        return ranked.sorted { $0.1 > $1.1 }.prefix(320).map(\.0)
    }

    func used(_ emoji: Emoji) {
        uses[emoji.glyph, default: 0] += 1
        recent.removeAll { $0 == emoji.glyph }
        recent.insert(emoji.glyph, at: 0)
        recent = Array(recent.prefix(24))
        let d = UserDefaults.standard
        d.set(uses, forKey: Self.usesKey)
        d.set(recent, forKey: Self.recentKey)
    }
}
