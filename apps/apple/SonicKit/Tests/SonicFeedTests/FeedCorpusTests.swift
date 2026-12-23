import Foundation
import SonicModel
import SonicSync
import SonicTestSupport
import Testing

@testable import SonicFeed

/// Reads every feed in fixtures/feeds (and the live copies, when the live check
/// has been run) and compares the normalised output with the expected file,
/// byte for byte in canonical form: the same test the Android app and the
/// Python reference run.
@Suite("Feed corpus")
struct FeedCorpusTests {
    struct Case: Sendable, CustomTestStringConvertible {
        let folder: String
        let name: String
        let feed: String
        let expected: String
        let feedURL: String
        var testDescription: String { name }
    }

    static func cases(in folder: String) throws -> [Case] {
        let manifest = try #require(
            try StrictJSONParser.parse(RepoRoot.bytes("fixtures/feeds/\(folder)/manifest.json")).objectValue)
        return try (manifest.array("cases") ?? []).map { value in
            let entry = try #require(value.objectValue)
            return Case(
                folder: folder,
                name: try #require(entry.string("name")),
                feed: try #require(entry.string("feed")),
                expected: try #require(entry.string("expected")),
                feedURL: try #require(entry.string("feedUrl")))
        }
    }

    static var hasLiveCopies: Bool {
        FileManager.default.fileExists(atPath: RepoRoot.path("fixtures/feeds/live/manifest.json").path)
    }

    static func liveCases() throws -> [Case] {
        hasLiveCopies ? try cases(in: "live") : []
    }

    private func check(_ fixture: Case) throws {
        let base = "fixtures/feeds/\(fixture.folder)/"
        let expected = String(decoding: try RepoRoot.bytes(base + fixture.expected), as: UTF8.self)
        let actual = CanonicalJSON.write(
            Self.normalised(try RepoRoot.bytes(base + fixture.feed), feedURL: fixture.feedURL))
        #expect(actual == expected, "\(Self.firstDifference(expected, actual))")
    }

    @Test("every corpus case gives its expected output", arguments: try cases(in: "cases"))
    func corpus(_ fixture: Case) throws {
        try check(fixture)
    }

    @Test("the corpus has its cases") func corpusHasCases() throws {
        #expect(try Self.cases(in: "cases").count >= 32)
    }

    @Test(
        "every live copy gives the reference reader's output",
        .enabled(if: hasLiveCopies, "run `sonic-tools feeds live` to check real feeds"),
        arguments: try liveCases())
    func live(_ fixture: Case) throws {
        try check(fixture)
    }

    @Test("a corpus case read twice gives the same output") func readTwice() throws {
        let data = try RepoRoot.bytes("fixtures/feeds/cases/typical.xml")
        let url = "https://feeds.example.com/typical.xml"
        #expect(
            CanonicalJSON.write(Self.normalised(data, feedURL: url))
                == CanonicalJSON.write(Self.normalised(data, feedURL: url)))
    }

    static func firstDifference(_ expected: String, _ actual: String) -> String {
        let a = expected.split(separator: "\n", omittingEmptySubsequences: false)
        let b = actual.split(separator: "\n", omittingEmptySubsequences: false)
        let line = a.indices.first { $0 >= b.count || a[$0] != b[$0] } ?? b.count
        let want = line < a.count ? String(a[line]) : "(end)"
        let got = line < b.count ? String(b[line]) : "(end)"
        return "line \(line + 1)\n  expected: \(want)\n  actual:   \(got)"
    }

    // MARK: - The normalised form of fixtures/feeds/normalised.schema.json

    private static func number(_ value: Int64?) -> JSONValue {
        value.map { .number(.of($0)) } ?? .null
    }

    private static func flag(_ value: Bool?) -> JSONValue {
        value.map(JSONValue.bool) ?? .null
    }

    static func normalised(_ data: [UInt8], feedURL: String) -> JSONObject {
        let feed: Feed
        do {
            feed = try FeedReader.read(data, feedURL: feedURL)
        } catch {
            return JSONObject([("error", .string(error.kind.rawValue))])
        }
        let text = JSONValue.string(orNull:)
        func people(_ people: [Person]) -> JSONValue {
            .array(
                people.map {
                    .object(
                        JSONObject([
                            ("name", .string($0.name)), ("role", .string($0.role)), ("link", text($0.link)),
                            ("imageUrl", text($0.imageURL)),
                        ]))
                })
        }
        func funding(_ funding: [Funding]) -> JSONValue {
            .array(funding.map { .object(JSONObject([("url", .string($0.url)), ("text", text($0.text))])) })
        }
        let podroll = feed.podroll.map {
            JSONValue.object(JSONObject([("feedUrl", .string($0.feedURL)), ("title", text($0.title))]))
        }
        let show = JSONObject([
            ("id", .string(feed.id.value)),
            ("podcastGuid", text(feed.podcastGuid)),
            ("title", text(feed.title)),
            ("author", text(feed.author)),
            ("description", text(feed.description)),
            ("link", text(feed.link)),
            ("imageUrl", text(feed.imageURL)),
            ("language", text(feed.language)),
            ("explicit", flag(feed.explicit)),
            ("type", text(feed.type)),
            ("newFeedUrl", text(feed.newFeedURL)),
            ("people", people(feed.people)),
            ("funding", funding(feed.funding)),
            ("podroll", .array(podroll)),
        ])
        let items = feed.items.map { item -> JSONValue in
            let enclosure: JSONValue =
                item.enclosure.map {
                    .object(
                        JSONObject([("url", .string($0.url)), ("type", text($0.type)), ("length", number($0.length))]))
                } ?? .null
            let transcripts = item.transcripts.map { transcript -> JSONValue in
                .object(
                    JSONObject([
                        ("url", .string(transcript.url)),
                        ("type", text(transcript.type)),
                        ("language", text(transcript.language)),
                        ("rel", text(transcript.rel)),
                    ]))
            }
            return .object(
                JSONObject([
                    ("key", .string(item.key)),
                    ("guid", text(item.guid)),
                    ("title", text(item.title)),
                    ("publishedAt", text(item.publishedAt?.canonical)),
                    ("enclosure", enclosure),
                    ("durationSec", number(item.durationSec)),
                    ("season", number(item.season)),
                    ("episode", number(item.episode)),
                    ("episodeType", text(item.episodeType)),
                    ("explicit", flag(item.explicit)),
                    ("link", text(item.link)),
                    ("imageUrl", text(item.imageURL)),
                    ("description", text(item.description)),
                    ("chaptersUrl", text(item.chaptersURL)),
                    ("transcripts", .array(transcripts)),
                    ("people", people(item.people)),
                    ("funding", funding(item.funding)),
                ]))
        }
        let skipped = feed.skipped.map { entry -> JSONValue in
            .object(JSONObject([("index", .number(.of(entry.index))), ("reason", .string(entry.reason.rawValue))]))
        }
        return JSONObject([("feed", .object(show)), ("items", .array(items)), ("skipped", .array(skipped))])
    }
}
