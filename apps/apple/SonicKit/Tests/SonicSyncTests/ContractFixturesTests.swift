import Foundation
import SonicModel
import SonicTestSupport
import Testing

@testable import SonicSync

/// Runs every fixture in schema/fixtures, the same ones the Python reference in
/// tools/ and the Android app run, so the three implementations cannot drift apart.
@Suite("Drive contract fixtures")
struct ContractFixturesTests {
    // MARK: - Loading

    static func json(_ relative: String) throws -> JSONObject {
        try #require(try StrictJSONParser.parse(RepoRoot.bytes("schema/fixtures/" + relative)).objectValue)
    }

    struct FileCase: Sendable, CustomTestStringConvertible {
        let file: String
        let kind: Kind
        let expect: Outcome
        let layer: Layer?
        let canonical: Bool?
        var testDescription: String { file }
    }

    static func fileCases() throws -> [FileCase] {
        try (json("files/manifest.json").array("fixtures") ?? []).map { value in
            let entry = try #require(value.objectValue)
            return FileCase(
                file: try #require(entry.string("file")),
                kind: try #require(Kind(rawValue: entry.string("kind") ?? "")),
                expect: try #require(Outcome(rawValue: entry.string("expect") ?? "")),
                layer: entry.string("layer").flatMap(Layer.init(rawValue:)),
                canonical: entry["canonical"]?.boolValue)
        }
    }

    struct CanonicalCase: Sendable, CustomTestStringConvertible {
        let kind: Kind
        let input: String
        let expected: String
        var testDescription: String { expected }
    }

    static func canonicalCases() throws -> [CanonicalCase] {
        try (json("canonical/manifest.json").array("cases") ?? []).map { value in
            let entry = try #require(value.objectValue)
            return CanonicalCase(
                kind: try #require(Kind(rawValue: entry.string("kind") ?? "")),
                input: try #require(entry.string("input")),
                expected: try #require(entry.string("expected")))
        }
    }

    static func mergeCases() throws -> [String] {
        try (json("merge/manifest.json").array("cases") ?? []).map { try #require($0.stringValue) }
    }

    // MARK: - Validity

    @Test("every validity fixture gives its outcome, layer and canonical flag", arguments: try fileCases())
    func validity(_ fixture: FileCase) throws {
        let bytes = try RepoRoot.bytes("schema/fixtures/files/" + fixture.file)
        let result = Validator.validate(fixture.kind, bytes: bytes, checkCanonical: true)
        #expect(result.outcome == fixture.expect, "\(result.errors)")
        if let layer = fixture.layer {
            #expect(result.layer == layer, "\(result.errors)")
        }
        if let canonical = fixture.canonical {
            #expect(result.canonical == canonical)
        }
    }

    @Test("there are validity fixtures and every one is listed") func thereAreValidityFixturesAndEveryOneIsListed()
        throws
    {
        let listed = Set(try Self.fileCases().map(\.file))
        #expect(listed.count >= 40)
        let root = RepoRoot.path("schema/fixtures/files")
        let enumerator = try #require(FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil))
        var onDisk = Set<String>()
        for case let url as URL in enumerator where !url.hasDirectoryPath && url.lastPathComponent != "manifest.json" {
            onDisk.insert(String(url.standardizedFileURL.path.dropFirst(root.standardizedFileURL.path.count + 1)))
        }
        #expect(onDisk == listed)
    }

    // MARK: - Canonical form

    @Test("every canonical fixture is written byte for byte", arguments: try canonicalCases())
    func canonical(_ fixture: CanonicalCase) throws {
        let input = try RepoRoot.bytes("schema/fixtures/canonical/" + fixture.input)
        let expected = try RepoRoot.bytes("schema/fixtures/canonical/" + fixture.expected)
        let parsed = try #require(try StrictJSONParser.parse(input).objectValue)
        #expect(Array(Normalise.write(fixture.kind, parsed).utf8) == expected)
        let again = try #require(try StrictJSONParser.parse(expected).objectValue)
        #expect(Array(Normalise.write(fixture.kind, again).utf8) == expected)
        let result = Validator.validate(fixture.kind, bytes: expected, checkCanonical: true)
        #expect(result.outcome == .valid && result.canonical == true)
    }

    // MARK: - Merge

    private static func side(_ value: JSONValue?) -> JSONObject? {
        value?.objectValue
    }

    @Test("every merge fixture gives its document, upload flag and guard", arguments: try mergeCases())
    func merge(_ name: String) throws {
        let fixture = try Self.json("merge/" + name)
        let kind = try #require(Kind(rawValue: fixture.string("kind") ?? ""))
        for sideName in ["local", "remote"] {
            if let document = Self.side(fixture[sideName]) {
                #expect(Validator.validate(kind, .object(document)).outcome == .valid, "\(sideName) is valid")
            }
        }
        let result = Merge.merge(
            kind,
            local: Self.side(fixture["local"]),
            remote: Self.side(fixture["remote"]),
            now: try Timestamps.parse(try #require(fixture.string("now"))),
            mode: fixture.string("mode") == "first-connect" ? .firstConnect : .sync)
        let expected = try #require(fixture["expected"]?.objectValue)
        let document = try #require(expected["document"]?.objectValue)
        #expect(CanonicalJSON.write(result.document) == Normalise.write(kind, document))
        #expect(result.uploadNeeded == expected["uploadNeeded"]?.boolValue)
        #expect(result.guardRequired?.rawValue == expected.string("guard"))
    }

    @Test("there are at least twenty merge fixtures") func thereAreAtLeastTwentyMergeFixtures() throws {
        #expect(try Self.mergeCases().count >= 20)
    }

    @Test("in sync mode the merged records do not depend on which side is local", arguments: try mergeCases())
    func symmetric(_ name: String) throws {
        let fixture = try Self.json("merge/" + name)
        guard fixture.string("mode") == "sync", let local = Self.side(fixture["local"]),
            let remote = Self.side(fixture["remote"])
        else { return }
        let kind = try #require(Kind(rawValue: fixture.string("kind") ?? ""))
        let now = try Timestamps.parse(try #require(fixture.string("now")))
        let forward = Merge.merge(kind, local: local, remote: remote, now: now).document
        let backward = Merge.merge(kind, local: remote, remote: local, now: now).document
        // Unknown top-level fields come from the remote side by design.
        #expect(forward.without(["futureTopLevel"]) == backward.without(["futureTopLevel"]))
    }

    @Test("an absent side merges like an empty one") func anAbsentSideMergesLikeAnEmptyOne() throws {
        let result = Merge.merge(
            .subscriptions, local: nil, remote: nil, now: try Timestamps.parse("2026-12-19T12:00:00Z"))
        #expect(
            result.document.without(["schemaVersion"])
                == JSONObject([("podcasts", .array([])), ("removed", .array([]))]))
        #expect(result.uploadNeeded)
    }

    // MARK: - Show ids

    @Test("the show id of every vector matches") func theShowIdOfEveryVectorMatches() throws {
        let vectors = try #require(try Self.json("ids/podcast-id.json").array("vectors"))
        #expect(!vectors.isEmpty)
        for value in vectors {
            let vector = try #require(value.objectValue)
            let id = PodcastID.of(
                feedURL: try #require(vector.string("feedUrl")), feedGuid: vector.string("feedGuid"))
            #expect(id.value == vector.string("id"), "\(vector.string("description") ?? "")")
        }
    }
}
