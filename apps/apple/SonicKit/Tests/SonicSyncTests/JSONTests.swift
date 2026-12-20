import Foundation
import Testing

@testable import SonicSync

@Suite("Strict JSON and canonical writing")
struct JSONTests {
    private func parse(_ text: String) throws -> JSONValue {
        try StrictJSONParser.parse(text)
    }

    private func refuses(_ bytes: [UInt8]) -> Bool {
        (try? StrictJSONParser.parse(bytes)) == nil
    }

    @Test("the syntax layer refuses what platforms disagree on")
    func refusals() {
        #expect(refuses([0xEF, 0xBB, 0xBF] + Array("{}".utf8)))  // byte-order mark
        #expect(refuses([0x22, 0xC3, 0x28, 0x22]))  // invalid UTF-8
        #expect(refuses([0x22, 0xED, 0xA0, 0x80, 0x22]))  // a surrogate encoded in UTF-8
        #expect(refuses(Array(#"{"a": 1, "a": 2}"#.utf8)))
        #expect(refuses(Array(#""\ud800""#.utf8)))
        #expect(refuses(Array(#""\udc00\ud800""#.utf8)))
        #expect(refuses(Array("1E400".utf8)))
        #expect(refuses(Array("NaN".utf8)))
        #expect(refuses(Array("[1,]".utf8)))
        #expect(refuses(Array("01".utf8)))
        #expect(refuses(Array("\"tab\there\"".utf8)))
        #expect(refuses(Array("{} x".utf8)))
        #expect(refuses([]))
    }

    @Test("keys are exact: canonically equivalent keys are two keys")
    func exactKeys() throws {
        let object = try #require(try parse("{\"caf\u{E9}\": 1, \"cafe\u{301}\": 2}").objectValue)
        #expect(object.count == 2)
        #expect(object["caf\u{E9}"] == .number(.of(1)))
        #expect(object["cafe\u{301}"] == .number(.of(2)))
    }

    @Test("escapes decode, including surrogate pairs")
    func escapes() throws {
        #expect(try parse(#""\ud83d\ude00 \u00e9 \/ \n""#) == .string("\u{1F600} \u{E9} / \n"))
    }

    @Test("a huge integer literal passes syntax and fails the rules layer")
    func hugeInteger() throws {
        let number = try #require(try parse(String(repeating: "9", count: 400)).numberValue)
        #expect(!number.double.isFinite)
        #expect(!number.isExactDouble)
    }

    @Test("integers are exact only when a double holds them")
    func exactness() throws {
        #expect(try #require(try parse("9007199254740992").numberValue).isExactDouble)
        #expect(!(try #require(try parse("9007199254740993").numberValue).isExactDouble))
        #expect(try #require(try parse("-0").numberValue).isExactDouble)
        // 2^70 is exact; 2^70 + 1 is not.
        #expect(try #require(try parse("1180591620717411303424").numberValue).isExactDouble)
        #expect(!(try #require(try parse("1180591620717411303425").numberValue).isExactDouble))
    }

    @Test("JSON Schema's integer is any number with no fractional part")
    func schemaInteger() throws {
        for literal in ["1", "1.0", "1e2", "-0", "1E+2"] {
            #expect(try #require(try parse(literal).numberValue).isInteger, "\(literal)")
        }
        for literal in ["1.5", "1e-2"] {
            #expect(!(try #require(try parse(literal).numberValue).isInteger), "\(literal)")
        }
    }

    @Test("numbers compare with schema bounds exactly")
    func bounds() throws {
        let big = try #require(try parse("9007199254740993").numberValue)
        #expect(big.compare(to: 9999) > 0)
        #expect(try #require(try parse("1").numberValue).compare(to: 1) == 0)
        #expect(try #require(try parse("1.0").numberValue).compare(to: 1) == 0)
        #expect(try #require(try parse("0.4").numberValue).compare(to: 0.5) < 0)
        #expect(try #require(try parse("-12").numberValue).compare(to: 0) < 0)
    }

    @Test("numbers are equal when every platform reads the same value")
    func numberEquality() throws {
        #expect(try parse("1") == (try parse("1.0")))
        #expect(try parse("100") == (try parse("1e2")))
        #expect(try parse("-0") == (try parse("0")))
        #expect(try parse("9007199254740993") != (try parse("9007199254740992")))
    }

    @Test("numbers are written as ECMAScript writes them")
    func ecmaNumbers() {
        let vectors: [(Double, String)] = [
            (0, "0"), (-0.0, "0"), (1, "1"), (1.5, "1.5"), (-2, "-2"), (100, "100"),
            (1e21, "1e+21"), (1e20, "100000000000000000000"), (1e-7, "1e-7"), (1e-6, "0.000001"),
            (123e-20, "1.23e-18"), (0.1 + 0.2, "0.30000000000000004"), (5e-324, "5e-324"),
            (1.7976931348623157e308, "1.7976931348623157e+308"), (9007199254740992, "9007199254740992"),
            (1.5e16, "15000000000000000"), (123456789.125, "123456789.125"), (-1.25e-10, "-1.25e-10"),
        ]
        for (value, expected) in vectors {
            #expect(EcmaNumber.format(value) == expected, "\(value)")
        }
    }

    @Test("written doubles read back to the same double")
    func ecmaRoundTrip() {
        var generator = SystemRandomNumberGenerator()
        for _ in 0..<20_000 {
            let value = Double(bitPattern: generator.next() & ~(0x7FF << 52) | (UInt64.random(in: 1...2046) << 52))
            #expect(Double(EcmaNumber.format(value)) == value, "\(value)")
        }
    }

    @Test("strings are escaped as RFC 8785 does")
    func stringEscapes() {
        #expect(CanonicalJSON.quote("a\"b\\c/d\u{7F}\u{2028}\u{E9}") == "\"a\\\"b\\\\c/d\u{7F}\u{2028}\u{E9}\"")
        #expect(CanonicalJSON.quote("\u{08}\u{0C}\n\r\t\u{01}\u{1F}") == #""\b\f\n\r\t\u0001\u001f""#)
    }

    @Test("objects are written with sorted keys, two-space indent and a final newline")
    func layout() throws {
        let value = try parse(#"{"b":[1,{}],"a":[],"\u00e9":{"z":null,"y":true}}"#)
        #expect(
            CanonicalJSON.write(value) == """
                {
                  "a": [],
                  "b": [
                    1,
                    {}
                  ],
                  "\u{E9}": {
                    "y": true,
                    "z": null
                  }
                }

                """)
    }
}
