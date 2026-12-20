import Testing

@testable import SonicFeed

/// What libxml2 (under Foundation's XMLParser) lets through or does differently
/// from expat, the reference's parser, and how the reader keeps them in step.
@Suite("Feed XML")
struct FeedXMLTests {
    private func read(_ xml: String) throws(FeedReadError) -> Feed {
        try FeedReader.read(Array(xml.utf8), feedURL: "https://feeds.example.com/test.xml")
    }

    private func error(_ xml: String) -> FeedReadError.Kind? {
        do {
            _ = try read(xml)
            return nil
        } catch {
            return error.kind
        }
    }

    private let feed = "<rss><channel><title>T</title><item><guid>1</guid></item></channel></rss>"

    @Test("an element with an unbound prefix is not XML")
    func unboundElementPrefix() {
        #expect(error("<rss><channel><foo:bar/></channel></rss>") == .notXML)
    }

    @Test("an attribute with an unbound prefix is not XML")
    func unboundAttributePrefix() {
        #expect(error(#"<rss><channel foo:x="1"/></rss>"#) == .notXML)
        #expect(error(#"<rss xmlns:foo="https://f.example/"><channel foo:x="1"/></rss>"#) == nil)
        #expect(error(#"<rss><channel xml:lang="en"/></rss>"#) == nil)
    }

    @Test("a prefix bound on a sibling is not in scope")
    func prefixScope() {
        let xml = #"<rss><channel><a xmlns:p="https://p.example/"/><p:b/></channel></rss>"#
        #expect(error(xml) == .notXML)
    }

    @Test("an undefined entity is not XML, with or without an external DOCTYPE")
    func undefinedEntity() {
        #expect(error("<rss><channel><title>a&nbsp;b</title></channel></rss>") == .notXML)
        let doctype =
            #"<!DOCTYPE rss PUBLIC "-//Netscape Communications//DTD RSS 0.91//EN" "http://my.netscape.com/publish/formats/rss-0.91.dtd">"#
        #expect(error(doctype + "<rss><channel><title>a&nbsp;b</title></channel></rss>") == .notXML)
        #expect(error("<?xml version=\"1.0\"?>\n<!-- old -->\n" + doctype + "\n" + feed) == nil)
        #expect(error(#"<!DOCTYPE rss SYSTEM "rss.dtd">"# + feed) == nil)
    }

    @Test("an internal DTD subset is refused before parsing")
    func internalSubset() {
        #expect(error(#"<!DOCTYPE rss [<!ENTITY a "aaaa">]><rss><channel/></rss>"#) == .notXML)
    }

    @Test("the declared encoding decides the decoding, not the parser")
    func declaredEncoding() throws {
        let bytes =
            Array("<?xml version='1.0' encoding='ISO-8859-1'?><rss><channel><title>Caf".utf8) + [0xE9]
            + Array("</title></channel></rss>".utf8)
        #expect(try FeedReader.read(bytes, feedURL: "https://x.example/").title == "Caf\u{E9}")
    }

    @Test("windows-1252's unassigned bytes are not valid")
    func windows1252Unassigned() {
        let bytes =
            Array("<?xml version=\"1.0\" encoding=\"windows-1252\"?><rss><channel><title>".utf8)
            + [0x81] + Array("</title></channel></rss>".utf8)
        #expect(throws: FeedReadError.self) { try FeedReader.read(bytes, feedURL: "https://x.example/") }
        let euro =
            Array("<?xml version=\"1.0\" encoding=\"windows-1252\"?><rss><channel><title>".utf8)
            + [0x80] + Array("</title></channel></rss>".utf8)
        #expect((try? FeedReader.read(euro, feedURL: "https://x.example/"))?.title == "\u{20AC}")
    }

    @Test("an encoding no platform knows is not XML")
    func unknownEncoding() {
        #expect(error(#"<?xml version="1.0" encoding="x-no-such-thing"?><rss><channel/></rss>"#) == .notXML)
    }

    @Test("attribute values are normalised as XML says; a character reference is kept")
    func attributeNormalisation() throws {
        let xml =
            "<rss xmlns:podcast=\"https://podcastindex.org/namespace/1.0\"><channel><item><guid>1</guid>"
            + "<podcast:transcript url=\"https://t.example/1\" type=\"a\tb\nc\" rel=\"x&#10;y\"/></item></channel></rss>"
        let transcript = try #require(try read(xml).items.first?.transcripts.first)
        #expect(transcript.type == "a b c")
        #expect(transcript.rel == "x\ny")
    }

    @Test("CR LF inside a value is two scalars, not one character")
    func crlfInURL() {
        #expect(FeedValues.httpURL("https://a.example/x\r\ny") == nil)
        #expect(FeedValues.httpURL("https://a.example/x\r\n") == "https://a.example/x")
    }

    @Test("digits are ASCII in every grammar")
    func asciiDigits() {
        #expect(FeedValues.wholeNumber("\u{0661}\u{0662}") == nil)
        #expect(FeedValues.durationSeconds("\u{0661}:00") == nil)
        #expect(FeedValues.feedDate("Tue, \u{0661}5 Dec 2026 12:00:00 GMT") == nil)
        #expect(FeedValues.wholeNumber("0012") == 12)
    }

    @Test("numbers past their limit are nil, however many digits")
    func limits() {
        #expect(FeedValues.wholeNumber("2147483647") == 2_147_483_647)
        #expect(FeedValues.wholeNumber("2147483648") == nil)
        #expect(FeedValues.wholeNumber(String(repeating: "9", count: 80)) == nil)
        #expect(FeedValues.durationSeconds(String(repeating: "0", count: 40) + "5:00") == 300)
        #expect(FeedValues.durationSeconds("99999999999999999999:00") == nil)
        #expect(
            FeedValues.decodeOnce("&#99999999999999999999; &#x110000; &#0; &#xD800; &#233;")
                == "&#99999999999999999999; &#x110000; &#0; &#xD800; \u{E9}")
    }
}
