import Foundation
import Testing
@testable import Isle

@Suite("Pinyin")
struct PinyinTests {
    @Test func namesForChinese() {
        #expect(Pinyin.names(for: "哔哩哔哩") == ["bi li bi li", "bilibili", "blbl"])
        #expect(Pinyin.names(for: "QQ浏览器").contains("qqllq"))
        #expect(Pinyin.names(for: "Safari").isEmpty)
    }

    @Test func pinyinFindsChineseApps() {
        func finds(_ query: String, _ name: String) -> Bool {
            FuzzyMatch.best(query, in: [name] + Pinyin.names(for: name)) != nil
        }
        #expect(finds("bili", "哔哩哔哩"))
        #expect(finds("bilibili", "哔哩哔哩"))
        #expect(finds("blbl", "哔哩哔哩"))
        #expect(finds("weixin", "微信"))
        #expect(finds("wx", "微信"))
        #expect(finds("xin", "微信"))
        #expect(finds("wangyiyun", "网易云音乐"))
        #expect(!finds("safari", "哔哩哔哩"))
    }

    @Test func firstSyllables() {
        #expect(Pinyin.firstSyllables(of: "bili") == ["bi"])
        #expect(Set(Pinyin.firstSyllables(of: "xian")) == ["xi", "xia", "xian"])
        #expect(Pinyin.firstSyllables(of: "zh") == ["zh"])
        #expect(Pinyin.firstSyllables(of: "report").isEmpty)
        #expect(Pinyin.firstSyllables(of: "b").isEmpty)
        #expect(Pinyin.firstSyllables(of: "12ab").isEmpty)
    }

    @Test func candidates() {
        let bi = Pinyin.candidates(for: "bili")
        #expect(bi.contains("比"))
        #expect(bi.contains("哔"))
        #expect(!bi.contains("李"))
        #expect(Pinyin.candidates(for: "report").isEmpty)
        #expect(Pinyin.candidates(for: "yi").count <= 160)
    }

    @Test func tableIsQuick() {
        let start = Date.now
        #expect(Pinyin.characters.count > 380)
        #expect(Date.now.timeIntervalSince(start) < 2)
    }
}
