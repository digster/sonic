/// Doubles written as ECMAScript's `Number.prototype.toString` writes them,
/// which is the number form of RFC 8785 and of the canonical writer.
///
/// The digits come from Swift's own `description`, which since Swift 5 gives
/// the shortest digits that read back to the same double, the closest of them
/// to the exact value (SwiftDtoa). Only the layout differs from ECMAScript's
/// (`1e-07` against `1e-7`, `1e+16` against `10000000000000000`), so the
/// digits are taken apart and laid out again here.
public enum EcmaNumber {
    private static let maxPlainExponent = 21
    private static let minPlainExponent = -6

    public static func format(_ value: Double) -> String {
        precondition(value.isFinite, "NaN and infinities cannot be written as JSON")
        if value == 0 { return "0" }  // also -0.0
        let (digits, pointPosition) = shortestDigits(abs(value))
        let text = layout(digits, pointPosition)
        return value < 0 ? "-" + text : text
    }

    /// The shortest round-trip digits without leading or trailing zeros, and n, the
    /// position of the decimal point: value = 0.d1d2…dk × 10^n.
    static func shortestDigits(_ value: Double) -> (digits: String, point: Int) {
        // Swift writes "123.0", "0.0001", "1e-07" or "1.2345e+16".
        let description = value.description
        let parts = description.split(separator: "e", maxSplits: 1)
        let exponent = parts.count == 2 ? Int(parts[1])! : 0
        let mantissa = parts[0]
        let integerPart = mantissa.split(separator: ".", omittingEmptySubsequences: false)[0]
        var digits = Array(mantissa.filter { $0 != "." })
        var point = integerPart.count + exponent
        while digits.first == "0" {
            digits.removeFirst()
            point -= 1
        }
        while digits.last == "0" {
            digits.removeLast()
        }
        return (String(digits), point)
    }

    private static func layout(_ digits: String, _ n: Int) -> String {
        let k = digits.count
        let characters = Array(digits)
        switch n {
        case k...maxPlainExponent:
            return digits + String(repeating: "0", count: n - k)
        case 1...maxPlainExponent:
            return String(characters[..<n]) + "." + String(characters[n...])
        case (minPlainExponent + 1)...0:
            return "0." + String(repeating: "0", count: -n) + digits
        default:
            let exponent = n - 1
            let mantissa = k == 1 ? digits : String(characters[0]) + "." + String(characters[1...])
            return mantissa + "e" + (exponent >= 0 ? "+" : "-") + String(abs(exponent))
        }
    }
}
