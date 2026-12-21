import Foundation
import SonicSync
import SonicTestSupport
import Testing

@testable import SonicDirectory

/// Every case in fixtures/directory: the directory's answers (byte for byte in
/// canonical form), pasted text and Spotify pages. The Python reference runs
/// the same cases (`tools/tests/test_discovery_fixtures.py`).
@Suite("Finding shows: shared fixtures")
struct DirectoryFixturesTests {
    struct ItunesCase: Sendable, CustomTestStringConvertible {
        let name: String
        let response: String
        let expected: String
        var testDescription: String { name }
    }

    struct LinkCase: Sendable, CustomTestStringConvertible {
        let input: String
        let expected: JSONObject
        var testDescription: String { input.debugDescription }
    }

    struct PageCase: Sendable, CustomTestStringConvertible {
        let name: String
        let page: String
        let link: SpotifyPage.Link
        let expected: JSONObject
        var testDescription: String { name }
    }

    static func manifest(_ path: String) throws -> [JSONObject] {
        let root = try #require(try StrictJSONParser.parse(RepoRoot.bytes("fixtures/directory/\(path)")).objectValue)
        return try (root.array("cases") ?? []).map { try #require($0.objectValue) }
    }

    static func itunesCases() throws -> [ItunesCase] {
        try manifest("itunes/manifest.json").map {
            ItunesCase(
                name: try #require($0.string("name")), response: try #require($0.string("response")),
                expected: try #require($0.string("expected")))
        }
    }

    static func linkCases() throws -> [LinkCase] {
        try manifest("links.json").map {
            LinkCase(input: try #require($0.string("input")), expected: try #require($0["expected"]?.objectValue))
        }
    }

    static func pageCases() throws -> [PageCase] {
        try manifest("spotify/manifest.json").map { entry in
            let link = try #require(entry.string("link"))
            return PageCase(
                name: try #require(entry.string("name")), page: try #require(entry.string("page")),
                link: try #require(SpotifyPage.Link(rawValue: link)),
                expected: try #require(entry["expected"]?.objectValue))
        }
    }

    // MARK: - The directory

    @Test("every directory answer gives its expected output", arguments: try itunesCases())
    func itunes(_ fixture: ItunesCase) throws {
        let base = "fixtures/directory/itunes/"
        let expected = String(decoding: try RepoRoot.bytes(base + fixture.expected), as: UTF8.self)
        let actual = CanonicalJSON.write(Self.json(try RepoRoot.bytes(base + fixture.response)))
        #expect(actual == expected)
    }

    /// The reader's output in the fixtures' JSON shape.
    static func json(_ bytes: [UInt8]) -> JSONValue {
        let shows: [DirectoryShow]
        do {
            shows = try DirectoryAnswer.read(bytes)
        } catch {
            return .object(JSONObject([("error", .string(error.kind.rawValue))]))
        }
        let number = { (value: Int64?) in value.map { JSONValue.number(.of($0)) } ?? .null }
        return .object(
            JSONObject([
                (
                    "shows",
                    .array(
                        shows.map { show in
                            .object(
                                JSONObject([
                                    ("id", .number(.of(show.id))), ("feedUrl", .string(show.feedURL)),
                                    ("title", .string(orNull: show.title)), ("author", .string(orNull: show.author)),
                                    ("artworkUrl", .string(orNull: show.artworkURL)),
                                    ("episodeCount", number(show.episodeCount)), ("genre", .string(orNull: show.genre)),
                                ]))
                        })
                )
            ]))
    }

    // MARK: - Pasted text

    @Test("every pasted text is read as the fixture says", arguments: try linkCases())
    func link(_ fixture: LinkCase) {
        #expect(Self.json(SearchInput.classify(fixture.input)) == fixture.expected)
    }

    static func json(_ input: SearchInput) -> JSONObject {
        switch input {
        case .empty: JSONObject([("kind", .string("empty"))])
        case .terms(let text): JSONObject([("kind", .string("terms")), ("text", .string(text))])
        case .feed(let url): JSONObject([("kind", .string("feed")), ("url", .string(url))])
        case .apple(let id): JSONObject([("kind", .string("apple")), ("id", .number(.of(id)))])
        case .spotifyShow(let id): JSONObject([("kind", .string("spotify-show")), ("id", .string(id))])
        case .spotifyEpisode(let id): JSONObject([("kind", .string("spotify-episode")), ("id", .string(id))])
        case .unsupported(let service):
            JSONObject([("kind", .string("unsupported")), ("service", .string(orNull: service?.rawValue))])
        }
    }

    // MARK: - Spotify pages

    @Test("every Spotify page names the fixture's show", arguments: try pageCases())
    func page(_ fixture: PageCase) throws {
        let html = String(decoding: try RepoRoot.bytes("fixtures/directory/spotify/\(fixture.page)"), as: UTF8.self)
        let actual =
            SpotifyPage.read(html, link: fixture.link).map {
                JSONObject([("title", .string($0.title)), ("publisher", .string(orNull: $0.publisher))])
            } ?? JSONObject([("error", .string("no-show"))])
        #expect(actual == fixture.expected)
    }

    // MARK: - The cases themselves

    @Test("every case file is listed, and every kind of input is covered")
    func coverage() throws {
        let fileManager = FileManager.default
        let itunes = Set(try Self.itunesCases().flatMap { [$0.response, $0.expected] })
        let onDisk = try fileManager.contentsOfDirectory(atPath: RepoRoot.path("fixtures/directory/itunes").path)
        #expect(itunes == Set(onDisk).subtracting(["manifest.json"]))
        let pages = Set(try Self.pageCases().map(\.page))
        let pagesOnDisk = try fileManager.contentsOfDirectory(atPath: RepoRoot.path("fixtures/directory/spotify").path)
        #expect(pages == Set(pagesOnDisk).subtracting(["manifest.json"]))
        let kinds = Set(try Self.linkCases().compactMap { $0.expected.string("kind") })
        #expect(kinds == ["empty", "terms", "feed", "apple", "spotify-show", "spotify-episode", "unsupported"])
    }
}
