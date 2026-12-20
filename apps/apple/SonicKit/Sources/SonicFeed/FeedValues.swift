import SonicModel

/// Turning feed text into values (fixtures/feeds/README.md, "Values"). A port of
/// `tools/src/sonic_tools/feeds/values.py` and the Android app's `FeedValues`:
/// every function takes an element's text (or nil) and returns a value or nil,
/// never throwing.
///
/// Every pattern is ASCII-only (`[0-9]`, never `\d`, which in Swift matches any
/// Unicode digit), matches the whole string, and runs scalar by scalar: by
/// default Swift's `Regex` matches grapheme clusters, in which CR LF is one
/// character.
enum FeedValues {
    static let maxInt32: Int64 = Int64(Int32.max)
    static let maxSafeInteger: Int64 = (1 << 53) - 1

    // The ASCII white space of Python's \s under re.ASCII.
    private static let space = #"[ \t\n\x{0B}\f\r]"#

    private nonisolated(unsafe) static let entity =
        #/&(?:#([0-9]+)|#[xX]([0-9A-Fa-f]+)|(amp|lt|gt|quot|apos));/#.matchingSemantics(.unicodeScalar)
    private nonisolated(unsafe) static let httpURLPattern =
        #/[Hh][Tt][Tt][Pp][Ss]?:\/\/[^ \t\r\n]+/#.matchingSemantics(.unicodeScalar)
    private nonisolated(unsafe) static let duration =
        #/(?:([0-9]+)|([0-9]+):([0-5]?[0-9])|([0-9]+):([0-5]?[0-9]):([0-5]?[0-9]))(?:\.[0-9]+)?/#
        .matchingSemantics(.unicodeScalar)

    // "Tue, 15 Dec 2026 12:00:00 +0000" and its variants; see the README for the grammar.
    private nonisolated(unsafe) static let rfc822 = try! Regex(
        "(?:[A-Za-z]+\(space)*,?\(space)*)?"
            + "([0-9]{1,2})\(space)+([A-Za-z]{3,})\\.?\(space)+([0-9]{4}|[0-9]{2})\(space)+"
            + "([0-9]{1,2}):([0-9]{2})(?::([0-9]{2}))?"
            + "(?:\(space)*([A-Za-z]+|[+-][0-9]{2}:?[0-9]{2}))?"
    ).matchingSemantics(.unicodeScalar)
    private nonisolated(unsafe) static let iso8601 = try! Regex(
        "([0-9]{4})-([0-9]{2})-([0-9]{2})"
            + "(?:[Tt ]([0-9]{2}):([0-9]{2})(?::([0-9]{2})(?:\\.([0-9]+))?)?"
            + "\(space)*([Zz]|[+-][0-9]{2}:?[0-9]{2})?)?"
    ).matchingSemantics(.unicodeScalar)

    private static let months = [
        "january", "february", "march", "april", "may", "june",
        "july", "august", "september", "october", "november", "december",
    ]

    /// RFC 822 zone names (plus UTC), in minutes east of UTC; other letters read as UTC.
    private static let zones: [String: Int] = [
        "UT": 0, "UTC": 0, "GMT": 0, "Z": 0,
        "EST": -300, "EDT": -240, "CST": -360, "CDT": -300,
        "MST": -420, "MDT": -360, "PST": -480, "PDT": -420,
    ]

    // MARK: - Text

    /// Strips XML whitespace (space, tab, CR, LF) from both ends; empty becomes nil.
    static func trim(_ text: String?) -> String? {
        guard let scalars = text?.unicodeScalars,
            let start = scalars.firstIndex(where: { !FeedText.isXMLSpace($0) }),
            let end = scalars.lastIndex(where: { !FeedText.isXMLSpace($0) })
        else { return nil }
        return String(scalars[start...end])
    }

    /// One line: every run of XML whitespace becomes one space, ends trimmed.
    static func line(_ text: String?) -> String? {
        guard let text else { return nil }
        var out = String.UnicodeScalarView()
        var inSpace = false
        for scalar in text.unicodeScalars {
            if FeedText.isXMLSpace(scalar) {
                if !inSpace { out.append(" ") }
                inSpace = true
            } else {
                out.append(scalar)
                inSpace = false
            }
        }
        return trim(String(out))
    }

    /// One more level of character references, in a single left-to-right pass, as in
    /// titles. References to impossible characters (`&#0;`, surrogates, past U+10FFFF)
    /// and other named entities are left as written.
    static func decodeOnce(_ text: String) -> String {
        text.replacing(entity) { match -> String in
            let (_, decimal, hexadecimal, name) = match.output
            if let name {
                return ["amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'"][String(name)]!
            }
            let code =
                decimal.map { bounded($0, radix: 10, limit: 0x10FFFF) }
                ?? hexadecimal.map { bounded($0, radix: 16, limit: 0x10FFFF) } ?? nil
            guard let code, code > 0, let scalar = Unicode.Scalar(UInt32(code)) else {
                return String(text[match.range])
            }
            return String(Character(scalar))
        }
    }

    /// Titles and names: decode once more, then make one line.
    static func titleText(_ text: String?) -> String? {
        text.flatMap { line(decodeOnce($0)) }
    }

    /// An absolute http or https URL (scheme in any case) with no whitespace; else nil.
    static func httpURL(_ text: String?) -> String? {
        guard let value = trim(text), value.wholeMatch(of: httpURLPattern) != nil else { return nil }
        return value
    }

    /// The trimmed, lowercased text when it is one of `allowed`.
    static func keyword(_ text: String?, allowed: [String]) -> String? {
        guard let value = trim(text)?.lowercased(), allowed.contains(where: { $0.exactlyEquals(value) }) else {
            return nil
        }
        return value
    }

    static func explicitFlag(_ text: String?) -> Bool? {
        switch trim(text)?.lowercased() {
        case "yes", "true", "explicit": true
        case "no", "false", "clean": false
        default: nil
        }
    }

    // MARK: - Numbers

    /// ASCII digits (leading zeros allowed) up to `maximum`; `0` only when `zero` allows it.
    static func wholeNumber(_ text: String?, maximum: Int64 = maxInt32, zero: Bool = true) -> Int64? {
        guard let value = trim(text), !value.isEmpty, value.unicodeScalars.allSatisfy(isASCIIDigit),
            let number = bounded(Substring(value), radix: 10, limit: maximum)
        else { return nil }
        return number == 0 && !zero ? nil : number
    }

    /// `itunes:duration` in whole seconds; zero, too large or any other form is nil.
    static func durationSeconds(_ text: String?) -> Int64? {
        guard let value = trim(text), let match = value.wholeMatch(of: duration) else { return nil }
        let groups = match.output
        // Any part past 2³¹ makes the whole too large, so bounded parts are enough.
        func part(_ digits: Substring?) -> Int64? { digits.flatMap { bounded($0, radix: 10, limit: maxInt32) } }
        let total: Int64?
        if let seconds = groups.1 {
            total = part(seconds)
        } else if let minutes = groups.2 {
            total = part(minutes).flatMap { m in part(groups.3).map { m * 60 + $0 } }
        } else {
            total = part(groups.4).flatMap { h in
                part(groups.5).flatMap { m in part(groups.6).map { (h * 60 + m) * 60 + $0 } }
            }
        }
        guard let total, total > 0, total <= maxInt32 else { return nil }
        return total
    }

    // MARK: - Dates

    /// A `pubDate` as an instant (milliseconds), or nil.
    static func feedDate(_ text: String?) -> Instant? {
        guard let value = trim(text) else { return nil }
        if let match = try? rfc822.wholeMatch(in: value) {
            let g = groups(match.output)
            guard let month = monthNumber(g[2]), let offset = offsetMinutes(g[7]) else { return nil }
            var year = Int(g[3])!
            if g[3].count == 2 { year += year < 50 ? 2000 : 1900 }
            return Instant(
                year: year, month: month, day: Int(g[1])!, hour: Int(g[4])!, minute: Int(g[5])!,
                second: Int(g[6].isEmpty ? "0" : g[6])!, offsetMinutes: offset)
        }
        if let match = try? iso8601.wholeMatch(in: value) {
            let g = groups(match.output)
            guard let offset = offsetMinutes(g[8] == "Z" || g[8] == "z" ? "" : g[8]) else { return nil }
            let fraction = String(g[7].prefix(3))
            return Instant(
                year: Int(g[1])!, month: Int(g[2])!, day: Int(g[3])!,
                hour: Int(g[4].isEmpty ? "0" : g[4])!, minute: Int(g[5].isEmpty ? "0" : g[5])!,
                second: Int(g[6].isEmpty ? "0" : g[6])!,
                millisecond: Int(fraction + String(repeating: "0", count: 3 - fraction.count))!,
                offsetMinutes: offset)
        }
        return nil
    }

    /// Capture groups as strings, empty for a group that did not take part.
    private static func groups(_ output: AnyRegexOutput) -> [String] {
        output.map { $0.substring.map(String.init) ?? "" }
    }

    private static func monthNumber(_ token: String) -> Int? {
        let lower = token.lowercased()
        return months.firstIndex { $0.hasPrefix(lower) }.map { $0 + 1 }
    }

    /// Minutes east of UTC; nil if a numeric offset is out of range.
    private static func offsetMinutes(_ zone: String) -> Int? {
        guard let sign = zone.first else { return 0 }
        guard sign == "+" || sign == "-" else { return zones[zone.uppercased()] ?? 0 }
        let digits = zone.dropFirst().filter { $0 != ":" }
        let hours = Int(digits.prefix(2))!
        let minutes = Int(digits.dropFirst(2))!
        guard hours <= 23, minutes <= 59 else { return nil }
        return (sign == "+" ? 1 : -1) * (hours * 60 + minutes)
    }

    // MARK: - Helpers

    private static func isASCIIDigit(_ scalar: Unicode.Scalar) -> Bool {
        ("0"..."9").contains(scalar)
    }

    /// The value of ASCII digits in `radix`, or nil when it exceeds `limit`. Leading
    /// zeros are allowed and any length is safe.
    static func bounded(_ digits: Substring, radix: Int64, limit: Int64) -> Int64? {
        var value: Int64 = 0
        for scalar in digits.unicodeScalars {
            guard let digit = Int64(String(scalar), radix: Int(radix)) else { return nil }
            value = value * radix + digit
            if value > limit { return nil }
        }
        return value
    }
}
