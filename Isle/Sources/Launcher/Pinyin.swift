import CoreFoundation
import Foundation

/// Pinyin for Chinese names, so "bili", "bi li" or "blbl" finds 哔哩哔哩.
nonisolated enum Pinyin {
    static func hasHan(_ text: String) -> Bool {
        text.unicodeScalars.contains { $0.properties.isIdeographic }
    }

    /// Other names to match a Chinese name by: its pinyin with spaces, run together, and
    /// its initials ("bi li bi li", "bilibili", "blbl"). Empty when it has no Chinese.
    static func names(for text: String) -> [String] {
        guard hasHan(text), let spaced = latin(text) else { return [] }
        let joined = spaced.filter { !$0.isWhitespace }
        var initials = ""
        for character in text {
            if character.unicodeScalars.contains(where: { $0.properties.isIdeographic }) {
                if let first = latin(String(character))?.first { initials.append(first) }
            } else if character.isLetter || character.isNumber {
                initials.append(contentsOf: character.lowercased())
            }
        }
        var names: [String] = []
        for name in [spaced, joined, initials] where !name.isEmpty && !names.contains(name) { names.append(name) }
        return names
    }

    /// Without tone marks, lowercased: "哔哩哔哩" → "bi li bi li".
    private static func latin(_ text: String) -> String? {
        text.applyingTransform(.mandarinToLatin, reverse: false)?
            .applyingTransform(.stripDiacritics, reverse: false)?
            .lowercased()
    }

    /// The common characters (GB 2312, the everyday ones first) by their reading.
    static let characters: [String: [Character]] = {
        var table: [String: [Character]] = [:]
        // Rows B0–D7 are the 3,755 everyday characters, D8–F7 the rest.
        for high in UInt8(0xB0)...0xF7 {
            for low in UInt8(0xA1)...0xFE {
                guard let text = String(data: Data([high, low]), encoding: encoding), let character = text.first,
                      hasHan(text), let reading = latin(text), !reading.contains(" ") else { continue }
                table[reading, default: []].append(character)
            }
        }
        return table
    }()

    private static let syllables = Set(characters.keys)
    private static let syllablePrefixes: Set<String> = {
        var prefixes = Set<String>()
        for syllable in syllables {
            for length in 1...syllable.count { prefixes.insert(String(syllable.prefix(length))) }
        }
        return prefixes
    }()

    /// The syllables a query could start with, when all of it reads as pinyin (the last
    /// syllable perhaps half typed): ["xi", "xian"] for "xian", [] for "report".
    static func firstSyllables(of query: String) -> [String] {
        let q = Array(query.lowercased().filter { !$0.isWhitespace })
        guard q.count >= 2, q.allSatisfy({ $0.isASCII && $0.isLetter }) else { return [] }
        let n = q.count
        func piece(_ start: Int, _ length: Int) -> String { String(q[start..<start + length]) }
        // fits(i, length): q[i...] can start with this piece.
        var rest = [Bool](repeating: false, count: n + 1)
        rest[n] = true
        func fits(_ i: Int, _ length: Int) -> Bool {
            let s = piece(i, length)
            if i + length == n { return syllablePrefixes.contains(s) }
            return syllables.contains(s) && rest[i + length]
        }
        for i in stride(from: n - 1, through: 0, by: -1) {
            rest[i] = (1...min(6, n - i)).contains { fits(i, $0) }
        }
        guard rest[0] else { return [] }
        return (1...min(6, n)).filter { fits(0, $0) }.map { piece(0, $0) }
    }

    /// Characters a name may contain to match a query of pinyin: those read as its first
    /// syllable, everyday ones first. Empty when the query isn't pinyin.
    static func candidates(for query: String, limit: Int = 160) -> [Character] {
        var everyday: [Character] = [], rest: [Character] = []
        for first in firstSyllables(of: query) {
            let readings = syllables.contains(first) ? [first] : syllables.filter { $0.hasPrefix(first) }.sorted()
            for reading in readings {
                for character in characters[reading] ?? [] {
                    guard !everyday.contains(character), !rest.contains(character) else { continue }
                    let isEveryday = (String(character).data(using: encoding)?.first ?? 0xFF) <= 0xD7
                    if isEveryday { everyday.append(character) } else { rest.append(character) }
                }
            }
        }
        return Array((everyday + rest).prefix(limit))
    }

    private static let encoding = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.EUC_CN.rawValue)))
}
