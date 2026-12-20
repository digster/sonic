import SonicModel

/// The bytes are not JSON the contract accepts (the "syntax" layer).
public struct JSONSyntaxError: Error, CustomStringConvertible, Sendable {
    public let message: String
    public var description: String { message }
}

/// A strict RFC 8259 reader for the Drive files (schema/README.md, "Reading a file").
///
/// Refused, beyond the grammar itself: a byte-order mark, invalid UTF-8,
/// duplicate object keys (compared exactly, scalar by scalar), decimal numbers
/// too large for a double (`1E400`) and lone surrogate escapes. Library parsers
/// differ on each of these, which is why the contract has its own reader.
/// A port of `StrictJsonParser` in the Android app.
public enum StrictJSONParser {
    static let maxDepth = 512

    public static func parse(_ bytes: [UInt8]) throws(JSONSyntaxError) -> JSONValue {
        if bytes.starts(with: [0xEF, 0xBB, 0xBF]) {
            throw JSONSyntaxError(message: "the file starts with a byte-order mark")
        }
        // Strict validation: overlong forms, encoded surrogates and stray bytes fail.
        guard String(validating: bytes, as: UTF8.self) != nil else {
            throw JSONSyntaxError(message: "not UTF-8")
        }
        var reader = Reader(bytes: bytes)
        reader.skipWhitespace()
        let value = try reader.value(depth: 0)
        reader.skipWhitespace()
        if !reader.atEnd { throw reader.failure("unexpected text after the value") }
        return value
    }

    public static func parse(_ text: String) throws(JSONSyntaxError) -> JSONValue {
        try parse(Array(text.utf8))
    }

    /// Reads UTF-8 bytes that are already known to be valid.
    private struct Reader {
        let bytes: [UInt8]
        var position = 0

        var atEnd: Bool { position >= bytes.count }

        func failure(_ message: String) -> JSONSyntaxError {
            JSONSyntaxError(message: "\(message) at byte \(position)")
        }

        mutating func skipWhitespace() {
            while !atEnd, [0x20, 0x09, 0x0A, 0x0D].contains(bytes[position]) {
                position += 1
            }
        }

        private func peek() throws(JSONSyntaxError) -> UInt8 {
            if atEnd { throw failure("unexpected end of input") }
            return bytes[position]
        }

        private mutating func expect(_ byte: UInt8) throws(JSONSyntaxError) {
            if try peek() != byte { throw failure("expected '\(Character(Unicode.Scalar(byte)))'") }
            position += 1
        }

        private mutating func literal(_ word: String) throws(JSONSyntaxError) {
            let expected = Array(word.utf8)
            guard bytes[position...].starts(with: expected) else { throw failure("unexpected character") }
            position += expected.count
        }

        mutating func value(depth: Int) throws(JSONSyntaxError) -> JSONValue {
            if depth > StrictJSONParser.maxDepth { throw failure("nested too deeply") }
            switch try peek() {
            case UInt8(ascii: "{"): return .object(try object(depth: depth))
            case UInt8(ascii: "["): return .array(try array(depth: depth))
            case UInt8(ascii: "\""): return .string(try string())
            case UInt8(ascii: "t"):
                try literal("true")
                return .bool(true)
            case UInt8(ascii: "f"):
                try literal("false")
                return .bool(false)
            case UInt8(ascii: "n"):
                try literal("null")
                return .null
            default: return .number(try number())
            }
        }

        private mutating func object(depth: Int) throws(JSONSyntaxError) -> JSONObject {
            try expect(UInt8(ascii: "{"))
            var members = JSONObject()
            skipWhitespace()
            if try peek() == UInt8(ascii: "}") {
                position += 1
                return members
            }
            while true {
                skipWhitespace()
                if try peek() != UInt8(ascii: "\"") { throw failure("expected a key") }
                let key = try string()
                if members.contains(key) { throw failure("duplicate object key \"\(key)\"") }
                skipWhitespace()
                try expect(UInt8(ascii: ":"))
                skipWhitespace()
                members[key] = try value(depth: depth + 1)
                skipWhitespace()
                switch try peek() {
                case UInt8(ascii: ","): position += 1
                case UInt8(ascii: "}"):
                    position += 1
                    return members
                default: throw failure("expected ',' or '}'")
                }
            }
        }

        private mutating func array(depth: Int) throws(JSONSyntaxError) -> [JSONValue] {
            try expect(UInt8(ascii: "["))
            var items: [JSONValue] = []
            skipWhitespace()
            if try peek() == UInt8(ascii: "]") {
                position += 1
                return items
            }
            while true {
                skipWhitespace()
                items.append(try value(depth: depth + 1))
                skipWhitespace()
                switch try peek() {
                case UInt8(ascii: ","): position += 1
                case UInt8(ascii: "]"):
                    position += 1
                    return items
                default: throw failure("expected ',' or ']'")
                }
            }
        }

        private mutating func hex4() throws(JSONSyntaxError) -> UInt32 {
            guard position + 4 <= bytes.count else { throw failure("short \\u escape") }
            var code: UInt32 = 0
            for _ in 0..<4 {
                guard let digit = Self.hexValue(bytes[position]) else { throw failure("bad \\u escape") }
                code = code * 16 + digit
                position += 1
            }
            return code
        }

        private static func hexValue(_ byte: UInt8) -> UInt32? {
            switch byte {
            case UInt8(ascii: "0")...UInt8(ascii: "9"): UInt32(byte - UInt8(ascii: "0"))
            case UInt8(ascii: "a")...UInt8(ascii: "f"): UInt32(byte - UInt8(ascii: "a") + 10)
            case UInt8(ascii: "A")...UInt8(ascii: "F"): UInt32(byte - UInt8(ascii: "A") + 10)
            default: nil
            }
        }

        /// A string's text: raw bytes are copied (they are valid UTF-8), escapes decoded.
        private mutating func string() throws(JSONSyntaxError) -> String {
            try expect(UInt8(ascii: "\""))
            var out: [UInt8] = []
            while true {
                let byte = try peek()
                position += 1
                switch byte {
                case UInt8(ascii: "\""):
                    return String(decoding: out, as: UTF8.self)
                case 0x00..<0x20:
                    throw failure("unescaped control character in a string")
                case UInt8(ascii: "\\"):
                    try escape(into: &out)
                default:
                    out.append(byte)
                }
            }
        }

        private mutating func escape(into out: inout [UInt8]) throws(JSONSyntaxError) {
            let kind = try peek()
            position += 1
            switch kind {
            case UInt8(ascii: "\""), UInt8(ascii: "\\"), UInt8(ascii: "/"): out.append(kind)
            case UInt8(ascii: "b"): out.append(0x08)
            case UInt8(ascii: "f"): out.append(0x0C)
            case UInt8(ascii: "n"): out.append(0x0A)
            case UInt8(ascii: "r"): out.append(0x0D)
            case UInt8(ascii: "t"): out.append(0x09)
            case UInt8(ascii: "u"):
                var code = try hex4()
                switch code {
                case 0xD800...0xDBFF:
                    // A high surrogate must be followed by an escaped low one.
                    guard bytes[position...].starts(with: [UInt8(ascii: "\\"), UInt8(ascii: "u")]) else {
                        throw failure("lone surrogate")
                    }
                    position += 2
                    let low = try hex4()
                    guard (0xDC00...0xDFFF).contains(low) else { throw failure("lone surrogate") }
                    code = 0x10000 + ((code - 0xD800) << 10) + (low - 0xDC00)
                case 0xDC00...0xDFFF:
                    throw failure("lone surrogate")
                default:
                    break
                }
                out.append(contentsOf: Array(String(Unicode.Scalar(code)!).utf8))
            default:
                throw failure("bad escape")
            }
        }

        private mutating func digits() -> Int {
            let start = position
            while !atEnd, (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(bytes[position]) {
                position += 1
            }
            return position - start
        }

        private mutating func number() throws(JSONSyntaxError) -> JSONNumber {
            let start = position
            if try peek() == UInt8(ascii: "-") { position += 1 }
            switch try peek() {
            case UInt8(ascii: "0"): position += 1
            case UInt8(ascii: "1")...UInt8(ascii: "9"): _ = digits()
            default: throw failure("unexpected character")
            }
            var decimal = false
            if !atEnd, bytes[position] == UInt8(ascii: ".") {
                position += 1
                if digits() == 0 { throw failure("digits expected after '.'") }
                decimal = true
            }
            if !atEnd, bytes[position] == UInt8(ascii: "e") || bytes[position] == UInt8(ascii: "E") {
                position += 1
                if !atEnd, bytes[position] == UInt8(ascii: "+") || bytes[position] == UInt8(ascii: "-") {
                    position += 1
                }
                if digits() == 0 { throw failure("digits expected in the exponent") }
                decimal = true
            }
            let number = JSONNumber(parsed: String(decoding: bytes[start..<position], as: UTF8.self))
            // An integer literal past a double's range parses here and fails the rules layer.
            if decimal, !number.double.isFinite {
                throw failure("number \(number.literal) is out of range for a double")
            }
            return number
        }
    }
}
