import Foundation
import Testing

@Suite("Launcher matching")
struct FuzzyMatchTests {
    @Test func everyCharacterInOrder() {
        #expect(FuzzyMatch.score("sfr", in: "Safari") != nil)
        #expect(FuzzyMatch.score("xyz", in: "Safari") == nil)
        #expect(FuzzyMatch.score("ifas", in: "Safari") == nil)
    }

    @Test func wordStartsBeatTheMiddle() throws {
        let starts = try #require(FuzzyMatch.score("vsc", in: "Visual Studio Code"))
        let middle = try #require(FuzzyMatch.score("vsc", in: "Previously scanned"))
        #expect(starts > middle)
    }

    @Test func camelCaseCountsAsAWordStart() throws {
        let camel = try #require(FuzzyMatch.score("ms", in: "MediaStore"))
        let plain = try #require(FuzzyMatch.score("ms", in: "Mediastore"))
        #expect(camel > plain)
    }

    @Test func ignoresCaseAndAccents() {
        #expect(FuzzyMatch.score("CAFE", in: "Café Menu") != nil)
    }

    @Test func exactAndPrefixRankFirst() throws {
        let exact = try #require(FuzzyMatch.best("Mail", in: ["Mail"]))
        let prefix = try #require(FuzzyMatch.best("Mail", in: ["Mailplane"]))
        let alias = try #require(FuzzyMatch.best("Mail", in: ["Inbox", "Mail"]))
        #expect(exact > prefix)
        #expect(exact > alias)
    }

    @Test func scatteredLettersAreNotGoodEnough() {
        #expect(FuzzyMatch.best("terminal", in: ["The Unarchiver"]) == nil)
        #expect(FuzzyMatch.best("term", in: ["Terminal"]) != nil)
    }
}

@Suite("Emoji")
struct EmojiIndexTests {
    private static let list = URL(filePath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appending(path: "Isle/Resources/emoji.txt")

    private func index() -> EmojiIndex {
        let index = EmojiIndex()
        index.load(contentsOf: Self.list)
        return index
    }

    @Test func listLoads() {
        let all = index().all
        #expect(all.count > 1800)
        #expect(all.first?.glyph == "😀")
        #expect(Set(all.map(\.group)) == Set(EmojiIndex.groups.map(\.id)))
    }

    @Test func nameAndKeywordsFindIt() {
        let index = index()
        #expect(index.search("thumbs up").first?.glyph == "👍")
        #expect(index.search(":+1:").first?.glyph == "👍")
        #expect(index.search("pizza").first?.glyph == "🍕")
        #expect(index.search("lol").contains { $0.glyph == "😂" })
        #expect(index.search("qqqqzz").isEmpty)
    }

    @Test func skinTonesGoAfterTheHand() {
        let thumbs = Emoji(glyph: "👍", name: "thumbs up", group: "people", tones: true, keywords: [])
        #expect(thumbs.glyph(tone: 0) == "👍")
        #expect(thumbs.glyph(tone: 1) == "👍🏻")
        #expect(thumbs.glyph(tone: 5) == "👍🏿")
        let wave = Emoji(glyph: "☝️", name: "index pointing up", group: "people", tones: true, keywords: [])
        #expect(wave.glyph(tone: 3) == "☝🏽")
        let smile = Emoji(glyph: "😀", name: "grinning face", group: "smileys", tones: false, keywords: [])
        #expect(smile.glyph(tone: 3) == "😀")
    }
}
