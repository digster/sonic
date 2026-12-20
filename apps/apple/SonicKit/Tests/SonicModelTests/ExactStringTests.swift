import Testing

@testable import SonicModel

@Suite("Exact strings")
struct ExactStringTests {
    @Test("canonically equivalent strings stay different")
    func noCanonicalEquivalence() {
        let precomposed = "caf\u{E9}"
        let decomposed = "cafe\u{301}"
        #expect(precomposed == decomposed)  // Swift's own String equality
        #expect(ExactString(precomposed) != ExactString(decomposed))
        #expect(Set([ExactString(precomposed), ExactString(decomposed)]).count == 2)
        #expect(!precomposed.exactlyEquals(decomposed))
    }

    @Test("order is by code point, which is UTF-8 byte order")
    func codePointOrder() {
        // UTF-16 order would put the emoji (a surrogate pair) before U+FF61.
        let sorted = ["\u{1F600}", "\u{FF61}", "\u{E9}", "a", "Z"].map(ExactString.init).sorted()
        #expect(sorted.map(\.value) == ["Z", "a", "\u{E9}", "\u{FF61}", "\u{1F600}"])
        #expect("a".codePointCompare("ab") == -1)
        #expect("b".codePointCompare("ab") == 1)
        #expect("ab".codePointCompare("ab") == 0)
    }
}
