import Testing

@testable import SonicModel

@Suite("Feed addresses and white space")
struct FeedAddressTests {
    @Test(
        "typed addresses are read as the phone reads them",
        arguments: [
            (" example.com/rss ", "https://example.com/rss"),
            ("feed://example.com/rss", "https://example.com/rss"),
            ("FEED://example.com/rss", "https://example.com/rss"),
            ("feed:http://example.com/rss", "http://example.com/rss"),
            ("itpc://example.com/rss", "https://example.com/rss"),
            ("pcast://example.com/rss", "https://example.com/rss"),
            ("podcast://example.com/rss", "https://example.com/rss"),
            ("HTTPS://RSS.example.com/Feed", "HTTPS://RSS.example.com/Feed"),
            ("http://example.com/rss", "http://example.com/rss"),
        ])
    func normalised(input: String, expected: String) {
        #expect(FeedAddress.normalise(input) == expected)
    }

    @Test("what is not a web address is refused", arguments: ["ftp://example.com/rss", "two words", "   ", ""])
    func refused(input: String) {
        #expect(FeedAddress.normalise(input) == nil)
    }

    @Test("white space is Unicode's White_Space property")
    func whiteSpace() {
        // U+001C is white space to Python's str.strip but not to Unicode.
        #expect("\u{1C}A\u{1C}".trimmingWhitespace == "\u{1C}A\u{1C}")
        #expect("\u{2003}A\u{205F}".trimmingWhitespace == "A")
        #expect(" a \u{3000}\n b ".collapsingWhitespace == "a b")
        #expect("a\u{200B}b".collapsingWhitespace == "a\u{200B}b")  // zero width space is not white space
        #expect("".collapsingWhitespace == "")
        #expect("a\u{A0}b".containsWhitespace)
        #expect("HTTPS://x".hasPrefixIgnoringASCIICase("https://"))
        #expect(!"ht".hasPrefixIgnoringASCIICase("https://"))
    }
}
