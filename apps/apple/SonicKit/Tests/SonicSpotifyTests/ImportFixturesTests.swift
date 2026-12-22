import Foundation
import SonicDirectory
import SonicModel
import SonicSync
import SonicTestSupport
import Testing

@testable import SonicSpotify

/// Every case in fixtures/spotify-import, which the Python reference passes too
/// (`tools/tests/test_spotify_import_fixtures.py`).
@Suite("The Spotify import: shared fixtures")
struct ImportFixturesTests {
    /// A case, read where it is checked, and named by what it covers.
    struct Case: Sendable, CustomTestStringConvertible {
        let raw: JSONObject
        var testDescription: String { raw.string("name") ?? raw.string("covers") ?? "?" }
    }

    static func cases(_ file: String, _ list: String = "cases") throws -> [Case] {
        let bytes = try RepoRoot.bytes("fixtures/spotify-import/\(file)")
        let root = try #require(try StrictJSONParser.parse(bytes).objectValue)
        return try #require(root.array(list)).map { Case(raw: try #require($0.objectValue)) }
    }

    @Test("titles fold as the reference folds them", arguments: try cases("titles.json", "folded"))
    func folded(_ fixture: Case) throws {
        let (text, folded) = (try #require(fixture.raw.string("text")), try #require(fixture.raw.string("folded")))
        #expect(ExactString(FoldedTitle(text).text) == ExactString(folded))
    }

    @Test("titles are as alike as the reference finds them", arguments: try cases("titles.json", "similarity"))
    func similarity(_ fixture: Case) throws {
        let (a, b) = (try #require(fixture.raw.string("a")), try #require(fixture.raw.string("b")))
        let expected = try #require(fixture.raw["similarity"]?.numberValue).double
        #expect(abs(FoldedTitle(a).similarity(to: FoldedTitle(b)) - expected) < 1e-12)
    }

    @Test("directory results rank as the reference ranks them", arguments: try cases("shows.json"))
    func shows(_ fixture: Case) throws {
        let show = try #require(fixture.raw["show"]?.objectValue)
        let results = try #require(fixture.raw.array("results")).enumerated().map { index, raw in
            let result = try #require(raw.objectValue)
            return DirectoryShow(
                id: Int64(index), feedURL: "https://feeds.example.com/\(index)", title: result.string("title"),
                author: result.string("author"))
        }
        let ranked = Matching.rank(
            results,
            for: SpotifyShow(id: "s", name: try #require(show.string("name")), publisher: show.string("publisher")))
        let actual = ranked.map {
            JSONValue.object(
                JSONObject([("result", .number(.of($0.result.id))), ("score", .number(.of($0.score)))]))
        }
        #expect(actual == fixture.raw.array("ranked"))
        let taken = Matching.taken(from: ranked).map { JSONValue.number(.of($0.result.id)) } ?? .null
        #expect(taken == fixture.raw["taken"])
    }

    @Test("saved episodes are found where the reference finds them", arguments: try cases("episodes.json"))
    func episodes(_ fixture: Case) throws {
        let raw = try #require(fixture.raw["episode"]?.objectValue)
        let episode = SpotifyEpisode(
            id: "e", name: try #require(raw.string("title")),
            releaseDate: try raw.string("releaseDate").map { try Timestamps.parse($0 + "T00:00:00Z") },
            show: SpotifyShow(id: "s", name: "Show"))
        let items = try #require(fixture.raw.array("items")).map { value in
            let item = try #require(value.objectValue)
            return (
                title: item.string("title"),
                publishedAt: try item.string("publishedAt").map { try Timestamps.parse($0) }
            )
        }
        let match = Matching.item(for: episode, in: Matching.FeedTitles(items))
        #expect(match.map { JSONValue.number(.of($0)) } ?? .null == fixture.raw["match"])
    }

    @Test("pages of the library read as the reference reads them", arguments: try cases("library/manifest.json"))
    func pages(_ fixture: Case) throws {
        let folder = "fixtures/spotify-import/library/"
        let bytes = try RepoRoot.bytes(folder + (try #require(fixture.raw.string("response"))))
        let expected = String(
            decoding: try RepoRoot.bytes(folder + (try #require(fixture.raw.string("expected")))), as: UTF8.self)
        #expect(CanonicalJSON.write(Self.json(bytes, kind: try #require(fixture.raw.string("kind")))) == expected)
    }

    /// The reader's output in the fixtures' JSON shape.
    static func json(_ bytes: [UInt8], kind: String) -> JSONValue {
        do {
            let (items, next) =
                if kind == "shows" {
                    try {
                        let page = try LibraryPage<SpotifyShow>(shows: bytes); return (page.items.map(json), page.next)
                    }()
                } else {
                    try {
                        let page = try LibraryPage<SpotifyEpisode>(episodes: bytes)
                        return (page.items.map(json), page.next)
                    }()
                }
            return .object(JSONObject([(kind, .array(items)), ("next", .string(orNull: next))]))
        } catch {
            return .object(JSONObject([("error", .string((error as? LibraryPageError)?.kind.rawValue ?? "\(error)"))]))
        }
    }

    private static func json(_ show: SpotifyShow) -> JSONValue {
        .object(
            JSONObject([
                ("id", .string(show.id)), ("name", .string(show.name)), ("publisher", .string(orNull: show.publisher)),
                ("url", .string(orNull: show.url)),
            ]))
    }

    private static func json(_ episode: SpotifyEpisode) -> JSONValue {
        .object(
            JSONObject([
                ("id", .string(episode.id)), ("name", .string(episode.name)),
                ("releaseDate", .string(orNull: episode.releaseDate.map { String($0.canonical.prefix(10)) })),
                ("show", json(episode.show)), ("url", .string(orNull: episode.url)),
            ]))
    }

    @Test("every page file is listed")
    func coverage() throws {
        let listed = Set(
            try Self.cases("library/manifest.json").flatMap {
                [try #require($0.raw.string("response")), try #require($0.raw.string("expected"))]
            })
        let folder = RepoRoot.path("fixtures/spotify-import/library").path
        #expect(
            listed == Set(try FileManager.default.contentsOfDirectory(atPath: folder)).subtracting(["manifest.json"]))
    }
}
