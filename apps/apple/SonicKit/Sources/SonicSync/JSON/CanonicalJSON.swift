import SonicModel

/// The canonical text of a JSON value (schema/README.md, "Canonical form"):
/// two-space indent, keys sorted by code point, RFC 8785 escapes and numbers,
/// a final newline. Two devices holding the same data write the same bytes.
///
/// Foundation's `JSONEncoder` is not used: it escapes `/`, formats doubles
/// its own way and sorts keys by Swift's `String` order.
public enum CanonicalJSON {
    public static func write(_ value: JSONValue) -> String {
        var out = ""
        write(value, indent: "", into: &out)
        out.append("\n")
        return out
    }

    public static func write(_ object: JSONObject) -> String {
        write(.object(object))
    }

    /// A number in canonical form; integers below 2⁵³ exactly, others as ECMAScript does.
    public static func number(_ number: JSONNumber) -> String {
        if let integer = number.integerText, number.isExactDouble, abs(number.double) < 9_007_199_254_740_992 {
            return integer
        }
        precondition(number.isExactDouble, "integer \(number.literal) is not exactly representable as a double")
        return EcmaNumber.format(number.double)
    }

    /// A string in quotes with RFC 8785 escapes: `"` `\` and U+0000 to U+001F only.
    public static func quote(_ text: String) -> String {
        var out = ""
        string(text, into: &out)
        return out
    }

    private static func string(_ text: String, into out: inout String) {
        out.append("\"")
        for scalar in text.unicodeScalars {
            switch scalar {
            case "\"": out.append("\\\"")
            case "\\": out.append("\\\\")
            case "\u{08}": out.append("\\b")
            case "\u{0C}": out.append("\\f")
            case "\n": out.append("\\n")
            case "\r": out.append("\\r")
            case "\t": out.append("\\t")
            case "\u{00}"..."\u{1F}":
                let hex = String(scalar.value, radix: 16)
                out.append("\\u" + String(repeating: "0", count: 4 - hex.count) + hex)
            default: out.unicodeScalars.append(scalar)
            }
        }
        out.append("\"")
    }

    private static func write(_ value: JSONValue, indent: String, into out: inout String) {
        switch value {
        case .null: out.append("null")
        case .bool(let flag): out.append(flag ? "true" : "false")
        case .number(let number): out.append(Self.number(number))
        case .string(let text): string(text, into: &out)
        case .array(let items):
            guard !items.isEmpty else {
                out.append("[]")
                return
            }
            let inner = indent + "  "
            out.append("[\n")
            for (index, item) in items.enumerated() {
                out.append(inner)
                write(item, indent: inner, into: &out)
                out.append(index < items.count - 1 ? ",\n" : "\n")
            }
            out.append(indent + "]")
        case .object(let object):
            guard !object.isEmpty else {
                out.append("{}")
                return
            }
            let inner = indent + "  "
            let keys = object.keys.sorted { ExactString($0) < ExactString($1) }
            out.append("{\n")
            for (index, key) in keys.enumerated() {
                out.append(inner)
                string(key, into: &out)
                out.append(": ")
                write(object[key]!, indent: inner, into: &out)
                out.append(index < keys.count - 1 ? ",\n" : "\n")
            }
            out.append(indent + "}")
        }
    }
}
