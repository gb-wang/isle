import Foundation
import Testing

@Suite("Calculator")
struct CalculatorTests {
    private let english = Locale(identifier: "en_US")
    private let german = Locale(identifier: "de_DE")

    private func answer(_ text: String, _ locale: Locale = Locale(identifier: "en_US")) -> String? {
        Calculator.evaluate(text, locale: locale)?.answer
    }

    @Test func arithmeticKeepsPrecedence() {
        #expect(answer("25x3") == "75")
        #expect(answer("2+3*4") == "14")
        #expect(answer("(2+3)*4") == "20")
        #expect(answer("2^10") == "1024")
        #expect(answer("-2^2") == "-4")
        #expect(answer("10 ÷ 4") == "2.5")
        #expect(answer("50%*8") == "4")
        #expect(answer("sqrt(16)+1") == "5")
    }

    @Test func showsTheExpressionWithRealSigns() throws {
        let result = try #require(Calculator.evaluate("25x30/7", locale: english))
        #expect(result.left == "25x30÷7")
        #expect(result.right == "107.1428571")
        #expect(result.leftLabel == "Expression")
    }

    @Test func readsAndWritesTheLocalesDecimalComma() {
        #expect(answer("25x30/7", german) == "107,1428571")
        #expect(answer("107,1428571-75", german) == "32,1428571")
        #expect(answer("1.5*2", german) == "3")
    }

    @Test func plainSearchesAreNotCalculations() {
        #expect(Calculator.evaluate("safari", locale: english) == nil)
        #expect(Calculator.evaluate("25", locale: english) == nil)
        #expect(Calculator.evaluate("-5", locale: english) == nil)
        #expect(Calculator.evaluate("2+", locale: english) == nil)
        #expect(Calculator.evaluate("1/0", locale: english) == nil)
        #expect(Calculator.evaluate("xbox", locale: english) == nil)
        #expect(Calculator.evaluate("max(2)", locale: english) == nil)
    }

    @Test func convertsUnits() throws {
        let miles = try #require(Calculator.evaluate("560 km to mi", locale: english))
        #expect(miles.right == "347.9678677 mi")
        #expect(miles.leftLabel == "Kilometers")
        #expect(miles.rightLabel == "Miles")
        #expect(answer("100 c in f") == "212 °F")
        #expect(answer("12in to cm") == "30.48 cm")
        #expect(answer("5 kilometers to meters") == "5000 m")
        #expect(answer("2 days to hours") == "48 h")
    }

    @Test func aLoneUnitGoesToItsCounterpart() {
        #expect(answer("30c") == "86 °F")
        #expect(answer("1 mi") == "1.609344 km")
    }

    @Test func unitsOfDifferentKindsDontMix() {
        #expect(Calculator.evaluate("5 km to kg", locale: english) == nil)
    }

    @Test func pixelsAndRems() throws {
        let rem = try #require(Calculator.evaluate("16px", locale: english))
        #expect(rem.right == "1 rem")
        #expect(rem.leftLabel == "Pixels")
        #expect(answer("1.5rem") == "24 px")
        #expect(answer("24 px to rem") == "1.5 rem")
    }

    @Test func timeBetweenZones() throws {
        let paris = try #require(TimeZone(identifier: "Europe/Paris"))
        // Noon UTC on a winter day: Paris is UTC+1, Los Angeles UTC−8.
        let now = Date(timeIntervalSince1970: 1_765_800_000)
        let result = try #require(Calculator.evaluate("6 pm to pst", locale: german, now: now, here: paris))
        #expect(result.left == "18:00")
        #expect(result.right == "09:00")
        #expect(result.leftLabel == "Paris")
        #expect(result.rightLabel == "Los Angeles")
        let tokyo = try #require(Calculator.evaluate("18:00 in tokyo", locale: german, now: now, here: paris))
        #expect(tokyo.right == "02:00")
        #expect(tokyo.rightLabel == "Tokyo · Next day")
        let source = try #require(Calculator.evaluate("9am new york to cet", locale: german, now: now, here: paris))
        #expect(source.right == "15:00")
        #expect(source.leftLabel == "New York")
    }

    @Test func numbersAloneArentTimes() {
        #expect(Calculator.evaluate("6 to pst", locale: english) == nil)
    }
}
