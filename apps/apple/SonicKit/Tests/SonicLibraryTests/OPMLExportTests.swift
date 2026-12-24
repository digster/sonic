import Foundation
import SonicModel
import SonicTestSupport
import Testing

@testable import SonicLibrary

/// Every case in fixtures/opml-export; the phone runs the same ones.
@Suite("Exporting shows as OPML")
struct OPMLExportTests {
    struct Case: Decodable, CustomTestStringConvertible {
        struct Show: Decodable {
            let feedUrl: String
            let title: String?
            let link: String?
            let folder: String?
        }

        let name: String
        let madeAt: Int64
        let shows: [Show]
        let opml: [String]

        var testDescription: String { name }
        var given: [OPMLShow] {
            shows.map { OPMLShow(feedURL: $0.feedUrl, title: $0.title, link: $0.link, folder: $0.folder) }
        }
    }

    private struct File: Decodable { let cases: [Case] }

    static let cases: [Case] = {
        // A file that cannot be read gives no cases, which `hasCases` reports.
        guard let bytes = try? RepoRoot.bytes("fixtures/opml-export/cases.json"),
            let file = try? JSONDecoder().decode(File.self, from: Data(bytes))
        else { return [] }
        return file.cases
    }()

    @Test("the shared cases are there")
    func hasCases() {
        #expect(!Self.cases.isEmpty)
    }

    @Test("every shared case, in whatever order the shows come", arguments: cases)
    func shared(_ given: Case) {
        let expected = given.opml.map { $0 + "\n" }.joined()
        #expect(OPML.write(given.given, madeAt: given.madeAt).exactlyEquals(expected))
        #expect(OPML.write(given.given.reversed(), madeAt: given.madeAt).exactlyEquals(expected))
    }

    @Test("what is written, Sonic reads back", arguments: cases)
    func readBack(_ given: Case) throws {
        let outlines = try OPML.read(Data(OPML.write(given.given, madeAt: given.madeAt).utf8))
        #expect(Set(outlines.map { ExactString($0.feedURL) }) == Set(given.shows.map { ExactString($0.feedUrl) }))
        #expect(outlines.count == given.shows.count)
        #expect(outlines.allSatisfy { $0.title != nil })
    }

    @Test("the library's shows are exported, and another library takes them in")
    func library() async throws {
        let fixture = try Fixture()
        #expect(try await fixture.library.exportOPML() == nil)
        for (path, title) in [("1?key=a&b", "One &amp; only"), ("2", "Two")] {
            fixture.transport.serve("https://a.example.com/\(path)", rss(title: title, items: [Item("a")]))
            _ = await fixture.library.follow("https://a.example.com/\(path)")
        }
        let first = try #require(try fixture.shows().first { $0.title == "Two" })
        try await fixture.library.move([first.showID], toFolder: "Craft")

        let opml = try #require(try await fixture.library.exportOPML())

        let made = OPML.write([], madeAt: fixture.clock.now().millisecondsSinceEpoch).split(separator: "\n")[4]
        #expect(opml.contains(made))
        #expect(opml.contains(#"<outline text="Craft" title="Craft">"#))
        #expect(opml.contains(#"text="One &amp; only""#))

        let other = try Fixture()
        other.transport.serve("https://a.example.com/1?key=a&b", rss(title: "One", items: [Item("a")]))
        other.transport.serve("https://a.example.com/2", rss(title: "Two", items: [Item("a")]))
        let result = try await other.library.importOPML(Data(opml.utf8))
        #expect(result == ImportResult(followed: 2, alreadyFollowed: 0, failed: []))
    }
}
