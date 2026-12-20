/// A JSON number, kept as its literal so nothing is lost before the contract's
/// rules apply.
///
/// As in RFC 8785, the value every platform agrees on is the IEEE 754 double
/// (`double`). An integer literal is also kept exactly (`integerText`), because
/// the contract refuses one that no double holds exactly: 2⁵³ + 1 is read as
/// 2⁵³ by Swift and Kotlin but exactly by Python.
public struct JSONNumber: Sendable, Hashable, CustomStringConvertible {
    public let literal: String
    /// The literal read as a double (correctly rounded; out of range gives ±infinity or 0).
    public let double: Double
    /// The exact integer of an integer literal, normalised (`-0` is `0`); nil for other literals.
    let integerText: String?

    /// A literal the parser has already checked against the JSON grammar.
    init(parsed literal: String) {
        self.literal = literal
        double = Double(literal) ?? .nan
        let isInteger = !literal.contains { $0 == "." || $0 == "e" || $0 == "E" }
        integerText = isInteger ? (literal == "-0" ? "0" : literal) : nil
    }

    public static func of(_ value: Int) -> JSONNumber { JSONNumber(parsed: String(value)) }

    public static func of(_ value: Int64) -> JSONNumber { JSONNumber(parsed: String(value)) }

    /// A double, written in its canonical (ECMAScript) form.
    public static func of(_ value: Double) -> JSONNumber { JSONNumber(parsed: EcmaNumber.format(value)) }

    public var description: String { literal }

    /// True when the literal has no fraction and no exponent.
    public var isIntegerLiteral: Bool { integerText != nil }

    /// JSON Schema's "integer": any number whose value has no fractional part.
    public var isInteger: Bool {
        isIntegerLiteral || (double.isFinite && double == double.rounded(.down))
    }

    /// Whether every platform reads this number as the same value. A decimal literal
    /// is read as its rounded double everywhere; an integer literal must be exact.
    public var isExactDouble: Bool {
        guard let integerText else { return true }
        guard double.isFinite else { return false }
        return Self.exactDecimal(ofIntegral: double) == integerText
    }

    /// Compares with a schema bound: integer literals exactly, others as doubles.
    /// Returns a negative number, zero or a positive number.
    public func compare(to bound: Double) -> Int {
        guard let integerText, abs(bound) < 1e15 else { return Self.sign(double, bound) }
        // Integer literals past 15 digits are beyond every bound the schemas use.
        let digits = integerText.hasPrefix("-") ? integerText.count - 1 : integerText.count
        if digits > 15 { return integerText.hasPrefix("-") ? -1 : 1 }
        // Below 10^15 both sides are exact doubles, so a double comparison is exact.
        return Self.sign(Double(Int64(integerText)!), bound)
    }

    // Two numbers are equal when every platform reads the same value.
    public static func == (lhs: JSONNumber, rhs: JSONNumber) -> Bool {
        if let a = lhs.integerText, let b = rhs.integerText { return a == b }
        return lhs.double == rhs.double
    }

    // Equal numbers have equal doubles (Swift hashes 0 and -0 alike).
    public func hash(into hasher: inout Hasher) {
        hasher.combine(double)
    }

    private static func sign(_ a: Double, _ b: Double) -> Int {
        a < b ? -1 : (a > b ? 1 : 0)
    }

    /// The exact decimal digits of a finite double that has no fractional part.
    static func exactDecimal(ofIntegral value: Double) -> String {
        if value == 0 { return "0" }
        if abs(value) < 9.2e18 { return String(Int64(value)) }
        // value = significand × 2^exponent, with a 53-bit integer significand.
        var digits: [UInt8] = []  // least significant first
        var significand = value.significandBitPattern | (1 << 52)
        while significand > 0 {
            digits.append(UInt8(significand % 10))
            significand /= 10
        }
        for _ in 0..<(Int(value.exponent) - 52) {
            var carry: UInt8 = 0
            for index in digits.indices {
                let doubled = digits[index] * 2 + carry
                digits[index] = doubled % 10
                carry = doubled / 10
            }
            if carry > 0 { digits.append(carry) }
        }
        let text = String(digits.reversed().map { Character(String($0)) })
        return value < 0 ? "-" + text : text
    }
}
