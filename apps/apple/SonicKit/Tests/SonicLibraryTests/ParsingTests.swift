import Foundation
import Testing

@testable import SonicLibrary

@Suite("OPML")
struct ParsingTests {
    @Test("OPML lists every feed once, folders included, in order")
    func opml() throws {
        let text = """
            <?xml version="1.0"?><opml version="2.0"><head/><body>
            <outline text="Tech"><outline type="rss" text="One" xmlUrl="https://a.example.com/1"/></outline>
            <outline type="rss" title="Two" text="Ignored" xmlUrl=" https://a.example.com/2 "/>
            <outline type="rss" text="One again" xmlUrl="https://a.example.com/1"/>
            <outline type="rss" text="  " xmlUrl="https://a.example.com/3"/>
            <outline text="no feed"/></body></opml>
            """
        let outlines = try OPML.read(Data(text.utf8))
        #expect(
            outlines.map(\.feedURL) == [
                "https://a.example.com/1", "https://a.example.com/2", "https://a.example.com/3",
            ])
        #expect(outlines.map(\.title) == ["One", "Two", nil])
    }

    @Test("a file that is not OPML, or not XML, is refused")
    func notOPML() {
        #expect(throws: OPMLError.self) { try OPML.read(Data("<rss/>".utf8)) }
        #expect(throws: OPMLError.self) { try OPML.read(Data("<opml><body>".utf8)) }
        #expect(throws: OPMLError.self) { try OPML.read(Data()) }
    }

    @Test("an OPML file in another declared encoding is read")
    func encodings() throws {
        let text =
            #"<?xml version="1.0" encoding="ISO-8859-1"?><opml><body><outline text="Caf\#u{E9}" xmlUrl="https://a.example.com/1"/></body></opml>"#
        let outlines = try OPML.read(try #require(text.data(using: .isoLatin1)))
        #expect(outlines.first?.title == "Café")
    }
}
