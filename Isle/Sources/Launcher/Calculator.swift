import Foundation

/// What the launcher's calculator shows: the expression on the left, the answer on the
/// right, each with a label (Expression and Result, Kilometers and Miles, two cities).
struct Calculation: Equatable {
    var left: String
    var leftLabel: String
    var right: String
    var rightLabel: String
    /// What Copy Answer copies and Use Answer types back into the field.
    var answer: String
}

/// The root search's calculator: arithmetic (`25x30/7`, `2^10`, `sqrt(2)`), units
/// (`560 km to mi`, `30c`), pixels and rems (`16px`), and times between zones
/// (`6 pm to pst`). Nil for anything else, so plain searches stay plain.
enum Calculator {
    static func evaluate(_ text: String, locale: Locale = .current, now: Date = .now, here: TimeZone = .current) -> Calculation? {
        let input = text.trimmingCharacters(in: .whitespaces)
        guard !input.isEmpty, input.count <= 200 else { return nil }
        let numbers = NumberStyle(locale: locale)
        if let time = TimeConversion.evaluate(input, numbers: numbers, now: now, here: here) { return time }
        if let unit = UnitConversion.evaluate(input, numbers: numbers, locale: locale) { return unit }
        return Arithmetic.evaluate(input, numbers: numbers)
    }
}

/// How numbers are read and written in the user's locale: "1,5" is 1.5 where the comma is
/// the decimal separator; "." is always read as one too.
struct NumberStyle {
    let decimal: Character

    init(locale: Locale) {
        decimal = locale.decimalSeparator?.first ?? "."
    }

    func parse(_ text: String) -> Double? {
        var cleaned = ""
        for character in text where character != " " {
            if character == "." || character == decimal {
                cleaned.append(".")
            } else if character == "," || character == "'" || character == "_" {
                continue // grouping
            } else {
                cleaned.append(character)
            }
        }
        return Double(cleaned)
    }

    /// Up to ten significant digits, no grouping, the locale's decimal separator.
    func format(_ value: Double) -> String {
        if value == value.rounded(), abs(value) < 1e15 {
            return String(format: "%.0f", value == 0 ? 0 : value)
        }
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.usesGroupingSeparator = false
        formatter.usesSignificantDigits = true
        formatter.maximumSignificantDigits = 10
        formatter.decimalSeparator = String(decimal)
        if abs(value) >= 1e15 || abs(value) < 1e-6 {
            formatter.numberStyle = .scientific
        }
        return formatter.string(from: NSNumber(value: value)) ?? String(value)
    }
}

// MARK: Arithmetic

/// + − × ÷ ^ and parentheses, `%` after a number for a hundredth, a few functions and
/// constants. A lone number isn't a calculation.
enum Arithmetic {
    static func evaluate(_ text: String, numbers: NumberStyle) -> Calculation? {
        // An operation after the first token ("-5" alone is just a number).
        guard let tokens = tokenize(text, numbers: numbers),
              tokens.enumerated().contains(where: { $0.offset > 0 && $0.element.isOperation })
                || tokens.contains(where: { if case .function = $0 { true } else { false } }) else { return nil }
        var parser = Parser(tokens: tokens)
        guard let value = parser.parseExpression(), parser.isAtEnd, value.isFinite else { return nil }
        let answer = numbers.format(value)
        return Calculation(left: display(text), leftLabel: "Expression", right: answer, rightLabel: "Result", answer: answer)
    }

    private static func display(_ text: String) -> String {
        text.replacingOccurrences(of: "*", with: "×")
            .replacingOccurrences(of: "/", with: "÷")
            .replacingOccurrences(of: " ", with: "")
    }

    enum Token: Equatable {
        case number(Double)
        case op(Character)
        case open, close
        case function(String)

        var isOperation: Bool {
            switch self {
            case .op, .function: true
            default: false
            }
        }
    }

    private static let functions: Set<String> = ["sqrt", "sin", "cos", "tan", "log", "ln", "abs", "round", "floor", "ceil"]

    static func tokenize(_ text: String, numbers: NumberStyle) -> [Token]? {
        var tokens: [Token] = []
        let characters = Array(text.lowercased())
        var index = 0
        while index < characters.count {
            let character = characters[index]
            if character == " " {
                index += 1
            } else if character.isNumber || character == "." || character == numbers.decimal {
                var end = index
                while end < characters.count,
                      characters[end].isNumber || characters[end] == "." || characters[end] == "," || characters[end] == numbers.decimal {
                    end += 1
                }
                guard let value = numbers.parse(String(characters[index..<end])) else { return nil }
                tokens.append(.number(value))
                index = end
            } else if "+-−*×x/÷^%".contains(character) {
                // "x" multiplies only between operands: 25x3, (2)x(3).
                if character == "x", !(tokens.last.map { if case .number = $0 { true } else { $0 == .close } } ?? false) {
                    return nil
                }
                let op: Character = switch character {
                case "−": "-"
                case "×", "x": "*"
                case "÷": "/"
                default: character
                }
                tokens.append(.op(op))
                index += 1
            } else if character == "(" {
                tokens.append(.open)
                index += 1
            } else if character == ")" {
                tokens.append(.close)
                index += 1
            } else if character.isLetter {
                var end = index
                while end < characters.count, characters[end].isLetter { end += 1 }
                let word = String(characters[index..<end])
                switch word {
                case "pi", "π": tokens.append(.number(.pi))
                case "e": tokens.append(.number(M_E))
                default:
                    guard functions.contains(word) else { return nil }
                    tokens.append(.function(word))
                }
                index = end
            } else if character == "π" {
                tokens.append(.number(.pi))
                index += 1
            } else {
                return nil
            }
        }
        return tokens
    }

    struct Parser {
        let tokens: [Token]
        var position = 0

        init(tokens: [Token]) { self.tokens = tokens }

        var isAtEnd: Bool { position == tokens.count }

        private var current: Token? { position < tokens.count ? tokens[position] : nil }

        mutating func parseExpression() -> Double? {
            guard var value = parseTerm() else { return nil }
            while case .op(let op) = current, op == "+" || op == "-" {
                position += 1
                guard let right = parseTerm() else { return nil }
                value = op == "+" ? value + right : value - right
            }
            return value
        }

        private mutating func parseTerm() -> Double? {
            guard var value = parseUnary() else { return nil }
            while case .op(let op) = current, op == "*" || op == "/" {
                position += 1
                guard let right = parseUnary() else { return nil }
                if op == "/" {
                    guard right != 0 else { return nil }
                    value /= right
                } else {
                    value *= right
                }
            }
            return value
        }

        private mutating func parseUnary() -> Double? {
            if case .op(let op) = current, op == "-" || op == "+" {
                position += 1
                guard let value = parseUnary() else { return nil }
                return op == "-" ? -value : value
            }
            return parsePower()
        }

        private mutating func parsePower() -> Double? {
            guard let base = parsePostfix() else { return nil }
            if case .op("^") = current {
                position += 1
                guard let exponent = parseUnary() else { return nil }
                return pow(base, exponent)
            }
            return base
        }

        private mutating func parsePostfix() -> Double? {
            guard var value = parsePrimary() else { return nil }
            while case .op("%") = current {
                position += 1
                value /= 100
            }
            return value
        }

        private mutating func parsePrimary() -> Double? {
            guard let token = current else { return nil }
            position += 1
            switch token {
            case .number(let value):
                return value
            case .open:
                guard let value = parseExpression(), current == .close else { return nil }
                position += 1
                return value
            case .function(let name):
                guard current == .open else { return nil }
                position += 1
                guard let argument = parseExpression(), current == .close else { return nil }
                position += 1
                return apply(name, argument)
            default:
                return nil
            }
        }

        private func apply(_ name: String, _ x: Double) -> Double? {
            switch name {
            case "sqrt": x >= 0 ? x.squareRoot() : nil
            case "sin": sin(x)
            case "cos": cos(x)
            case "tan": tan(x)
            case "log": x > 0 ? log10(x) : nil
            case "ln": x > 0 ? log(x) : nil
            case "abs": abs(x)
            case "round": x.rounded()
            case "floor": floor(x)
            case "ceil": ceil(x)
            default: nil
            }
        }
    }
}

// MARK: Units

enum UnitConversion {
    struct Known {
        var unit: Dimension
        var symbol: String
        var name: String
        /// Where a lone "30c" or "5 km" goes.
        var counterpart: String?
    }

    /// By every name it's typed as, lowercased.
    static let units: [String: Known] = {
        var table: [String: Known] = [:]
        func add(_ names: [String], _ unit: Dimension, _ symbol: String, _ name: String, to counterpart: String? = nil) {
            for alias in names { table[alias] = Known(unit: unit, symbol: symbol, name: name, counterpart: counterpart) }
        }
        add(["mm", "millimeter", "millimeters", "millimetre", "millimetres"], UnitLength.millimeters, "mm", "Millimeters")
        add(["cm", "centimeter", "centimeters", "centimetre", "centimetres"], UnitLength.centimeters, "cm", "Centimeters", to: "in")
        add(["m", "meter", "meters", "metre", "metres"], UnitLength.meters, "m", "Meters", to: "ft")
        add(["km", "kilometer", "kilometers", "kilometre", "kilometres"], UnitLength.kilometers, "km", "Kilometers", to: "mi")
        add(["in", "inch", "inches", "\""], UnitLength.inches, "in", "Inches", to: "cm")
        add(["ft", "foot", "feet", "'"], UnitLength.feet, "ft", "Feet", to: "m")
        add(["yd", "yard", "yards"], UnitLength.yards, "yd", "Yards", to: "m")
        add(["mi", "mile", "miles"], UnitLength.miles, "mi", "Miles", to: "km")
        add(["nmi", "nautical mile", "nautical miles"], UnitLength.nauticalMiles, "nmi", "Nautical Miles", to: "km")
        add(["mg", "milligram", "milligrams"], UnitMass.milligrams, "mg", "Milligrams")
        add(["g", "gram", "grams"], UnitMass.grams, "g", "Grams", to: "oz")
        add(["kg", "kilo", "kilos", "kilogram", "kilograms"], UnitMass.kilograms, "kg", "Kilograms", to: "lb")
        add(["t", "tonne", "tonnes"], UnitMass.metricTons, "t", "Tonnes")
        add(["oz", "ounce", "ounces"], UnitMass.ounces, "oz", "Ounces", to: "g")
        add(["lb", "lbs", "pound", "pounds"], UnitMass.pounds, "lb", "Pounds", to: "kg")
        add(["st", "stone", "stones"], UnitMass.stones, "st", "Stone", to: "kg")
        add(["c", "°c", "celsius", "degc"], UnitTemperature.celsius, "°C", "Celsius", to: "f")
        add(["f", "°f", "fahrenheit", "degf"], UnitTemperature.fahrenheit, "°F", "Fahrenheit", to: "c")
        add(["k", "kelvin"], UnitTemperature.kelvin, "K", "Kelvin")
        add(["ml", "milliliter", "milliliters", "millilitre", "millilitres"], UnitVolume.milliliters, "mL", "Milliliters")
        add(["l", "liter", "liters", "litre", "litres"], UnitVolume.liters, "L", "Liters", to: "gal")
        add(["tsp", "teaspoon", "teaspoons"], UnitVolume.teaspoons, "tsp", "Teaspoons")
        add(["tbsp", "tablespoon", "tablespoons"], UnitVolume.tablespoons, "tbsp", "Tablespoons")
        add(["cup", "cups"], UnitVolume.cups, "cup", "Cups", to: "ml")
        add(["floz", "fl oz", "fluid ounce", "fluid ounces"], UnitVolume.fluidOunces, "fl oz", "Fluid Ounces", to: "ml")
        add(["pt", "pint", "pints"], UnitVolume.pints, "pt", "Pints")
        add(["qt", "quart", "quarts"], UnitVolume.quarts, "qt", "Quarts")
        add(["gal", "gallon", "gallons"], UnitVolume.gallons, "gal", "Gallons", to: "l")
        add(["km/h", "kmh", "kph"], UnitSpeed.kilometersPerHour, "km/h", "Kilometers per Hour", to: "mph")
        add(["mph"], UnitSpeed.milesPerHour, "mph", "Miles per Hour", to: "km/h")
        add(["m/s"], UnitSpeed.metersPerSecond, "m/s", "Meters per Second", to: "km/h")
        add(["kn", "knot", "knots"], UnitSpeed.knots, "kn", "Knots", to: "km/h")
        add(["m2", "m²", "sqm"], UnitArea.squareMeters, "m²", "Square Meters", to: "ft2")
        add(["km2", "km²"], UnitArea.squareKilometers, "km²", "Square Kilometers", to: "mi2")
        add(["ft2", "ft²", "sqft"], UnitArea.squareFeet, "ft²", "Square Feet", to: "m2")
        add(["mi2", "mi²"], UnitArea.squareMiles, "mi²", "Square Miles", to: "km2")
        add(["ha", "hectare", "hectares"], UnitArea.hectares, "ha", "Hectares", to: "acre")
        add(["acre", "acres", "ac"], UnitArea.acres, "ac", "Acres", to: "ha")
        add(["b", "byte", "bytes"], UnitInformationStorage.bytes, "B", "Bytes")
        add(["kb", "kilobyte", "kilobytes"], UnitInformationStorage.kilobytes, "KB", "Kilobytes")
        add(["mb", "megabyte", "megabytes"], UnitInformationStorage.megabytes, "MB", "Megabytes")
        add(["gb", "gigabyte", "gigabytes"], UnitInformationStorage.gigabytes, "GB", "Gigabytes")
        add(["tb", "terabyte", "terabytes"], UnitInformationStorage.terabytes, "TB", "Terabytes")
        add(["kib"], UnitInformationStorage.kibibytes, "KiB", "Kibibytes")
        add(["mib"], UnitInformationStorage.mebibytes, "MiB", "Mebibytes")
        add(["gib"], UnitInformationStorage.gibibytes, "GiB", "Gibibytes")
        add(["ms", "millisecond", "milliseconds"], UnitDuration.milliseconds, "ms", "Milliseconds")
        add(["s", "sec", "secs", "second", "seconds"], UnitDuration.seconds, "s", "Seconds")
        add(["min", "mins", "minute", "minutes"], UnitDuration.minutes, "min", "Minutes")
        add(["h", "hr", "hrs", "hour", "hours"], UnitDuration.hours, "h", "Hours", to: "min")
        let day = UnitDuration(symbol: "d", converter: UnitConverterLinear(coefficient: 86_400))
        add(["d", "day", "days"], day, "d", "Days", to: "h")
        let week = UnitDuration(symbol: "wk", converter: UnitConverterLinear(coefficient: 604_800))
        add(["wk", "week", "weeks"], week, "wk", "Weeks", to: "d")
        return table
    }()

    /// "560 km to mi", "560km in miles", "30 c", "16px", "2 rem to px".
    static func evaluate(_ text: String, numbers: NumberStyle, locale: Locale) -> Calculation? {
        let lowered = text.lowercased()
        var source = lowered
        var target: String?
        for separator in [" to ", " in ", " as ", " = ", " -> ", " → "] {
            if let range = lowered.range(of: separator, options: .backwards) {
                source = String(lowered[..<range.lowerBound])
                target = String(lowered[range.upperBound...]).trimmingCharacters(in: .whitespaces)
                break
            }
        }
        guard let (value, unitName) = split(source.trimmingCharacters(in: .whitespaces), numbers: numbers) else { return nil }
        if let pixels = pixelsAndRems(value, unitName, target, numbers: numbers) { return pixels }
        guard let from = units[unitName] else { return nil }
        let toName = target ?? from.counterpart
        guard let toName, let to = units[toName], kind(of: to.unit) == kind(of: from.unit), to.symbol != from.symbol else {
            return nil
        }
        let converted = Measurement(value: value, unit: from.unit).converted(to: to.unit).value
        guard converted.isFinite else { return nil }
        let answer = numbers.format(converted) + " " + to.symbol
        return Calculation(left: numbers.format(value) + " " + from.symbol, leftLabel: from.name,
                           right: answer, rightLabel: to.name, answer: answer)
    }

    /// What a unit measures; the system's own units are private subclasses, so the class alone won't do.
    private static func kind(of unit: Dimension) -> String {
        switch unit {
        case is UnitLength: "length"
        case is UnitMass: "mass"
        case is UnitTemperature: "temperature"
        case is UnitVolume: "volume"
        case is UnitSpeed: "speed"
        case is UnitArea: "area"
        case is UnitInformationStorage: "data"
        case is UnitDuration: "duration"
        default: String(describing: type(of: unit))
        }
    }

    /// The leading number and the rest: "560km" and "560 km" both.
    private static func split(_ text: String, numbers: NumberStyle) -> (Double, String)? {
        var end = text.startIndex
        if end < text.endIndex, text[end] == "-" { end = text.index(after: end) }
        while end < text.endIndex, text[end].isNumber || text[end] == "." || text[end] == "," || text[end] == numbers.decimal {
            end = text.index(after: end)
        }
        let number = String(text[..<end])
        let unit = text[end...].trimmingCharacters(in: .whitespaces)
        guard !unit.isEmpty, let value = numbers.parse(number) else { return nil }
        return (value, unit)
    }

    /// CSS pixels and rems at 16 px to the rem.
    private static func pixelsAndRems(_ value: Double, _ unit: String, _ target: String?, numbers: NumberStyle) -> Calculation? {
        let isPixels = unit == "px"
        guard isPixels || unit == "rem" || unit == "em" else { return nil }
        let wanted = target ?? (isPixels ? "rem" : "px")
        guard isPixels ? (wanted == "rem" || wanted == "em") : wanted == "px" else { return nil }
        let result = isPixels ? value / 16 : value * 16
        let answer = numbers.format(result) + (isPixels ? " rem" : " px")
        return Calculation(left: numbers.format(value) + (isPixels ? " px" : " rem"), leftLabel: isPixels ? "Pixels" : "REM",
                           right: answer, rightLabel: isPixels ? "REM" : "Pixels", answer: answer)
    }
}

// MARK: Time zones

/// "6 pm to pst", "18:00 in tokyo", "now in london", "9am cet to new york".
enum TimeConversion {
    static func evaluate(_ text: String, numbers: NumberStyle, now: Date, here: TimeZone) -> Calculation? {
        let lowered = text.lowercased()
        guard let range = lowered.range(of: " to ", options: .backwards) ?? lowered.range(of: " in ", options: .backwards) else {
            return nil
        }
        let left = lowered[..<range.lowerBound].trimmingCharacters(in: .whitespaces)
        let right = lowered[range.upperBound...].trimmingCharacters(in: .whitespaces)
        guard let target = zone(named: right) else { return nil }
        // The time, then optionally its zone: "9am cet".
        var source = here
        var timeText = left
        // The longest zone name at the end: "9am new york".
        for space in left.indices where left[space] == " " {
            if let named = zone(named: String(left[left.index(after: space)...])) {
                source = named
                timeText = String(left[..<space]).trimmingCharacters(in: .whitespaces)
                break
            }
        }
        guard let date = time(timeText, in: source, now: now) else { return nil }
        let leftTime = format(date, in: source)
        let rightTime = format(date, in: target)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = source
        let sourceDay = calendar.dateComponents([.year, .month, .day], from: date)
        calendar.timeZone = target
        let targetDay = calendar.dateComponents([.year, .month, .day], from: date)
        var targetLabel = city(target)
        if sourceDay != targetDay {
            let sourceDate = Calendar(identifier: .gregorian).date(from: sourceDay) ?? date
            let targetDate = Calendar(identifier: .gregorian).date(from: targetDay) ?? date
            targetLabel += targetDate > sourceDate ? " · Next day" : " · Day before"
        }
        return Calculation(left: leftTime, leftLabel: city(source), right: rightTime, rightLabel: targetLabel, answer: rightTime)
    }

    /// An abbreviation (PST, CET, UTC) or a city in a zone's name (Tokyo, New York).
    static func zone(named name: String) -> TimeZone? {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        guard trimmed.count >= 2 else { return nil }
        if let id = TimeZone.abbreviationDictionary.first(where: { $0.key.lowercased() == trimmed })?.value {
            return TimeZone(identifier: id)
        }
        if trimmed == "utc" || trimmed == "gmt" { return TimeZone(identifier: "UTC") }
        let wanted = trimmed.replacingOccurrences(of: " ", with: "_")
        guard let id = TimeZone.knownTimeZoneIdentifiers.first(where: {
            $0.split(separator: "/").last.map { $0.lowercased() == wanted } ?? false
        }) else { return nil }
        return TimeZone(identifier: id)
    }

    /// Today's date at that time in that zone: "6 pm", "6pm", "6:30 am", "18:00", "now".
    private static func time(_ text: String, in zone: TimeZone, now: Date) -> Date? {
        if text == "now" { return now }
        var rest = text.replacingOccurrences(of: " ", with: "")
        var offset = 0
        if rest.hasSuffix("am") || rest.hasSuffix("pm") {
            offset = rest.hasSuffix("pm") ? 12 : 0
            rest.removeLast(2)
        } else if !rest.contains(":") {
            return nil // "6 to pst" is too thin to be a time
        }
        let parts = rest.split(separator: ":", omittingEmptySubsequences: false)
        guard (1...2).contains(parts.count), let hour = Int(parts[0]),
              parts.count == 1 || parts[1].count == 2, let minute = parts.count == 2 ? Int(parts[1]) : 0,
              (0..<60).contains(minute) else { return nil }
        var hour24 = hour
        if text.hasSuffix("am") || text.hasSuffix("pm") {
            guard (1...12).contains(hour) else { return nil }
            hour24 = hour % 12 + offset
        }
        guard (0..<24).contains(hour24) else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        return calendar.date(bySettingHour: hour24, minute: minute, second: 0, of: now)
    }

    private static func format(_ date: Date, in zone: TimeZone) -> String {
        var style = Date.FormatStyle(date: .omitted, time: .shortened)
        style.timeZone = zone
        return date.formatted(style)
    }

    static func city(_ zone: TimeZone) -> String {
        if zone.identifier == "UTC" || zone.identifier == "GMT" { return "UTC" }
        return zone.identifier.split(separator: "/").last.map { $0.replacingOccurrences(of: "_", with: " ") } ?? zone.identifier
    }
}
