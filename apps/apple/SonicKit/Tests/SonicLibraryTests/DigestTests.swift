import Foundation
import SonicDriveTestSupport
import SonicModel
import SonicSync
import SonicTestSupport
import SwiftData
import Testing

@testable import SonicLibrary

/// Digests and the transcripts made with them: kept, synced between two devices, and gone together.
@Suite("Digests in the library and on Drive")
struct DigestTests {
    private static let show = DriveSyncTests.show
    private static let episode = EpisodeRef(showID: show, guid: "ep-1")
    private static let said = [
        TranscriptParagraph(startMs: 0, speaker: nil, text: "Welcome back."),
        TranscriptParagraph(startMs: 61_200, speaker: nil, text: "Let’s start with the apples."),
    ]
    private static let digest = EpisodeDigest(
        audioMs: 317_000, summary: "Old apples, and how to graft them.", points: ["Eleven are left."],
        chapters: [Chapter(startMs: 0, title: "Hello"), Chapter(startMs: 56_110, title: "Lost apples")],
        ads: [.init(startMs: 130_020, endMs: 171_180)])

    private let drive = InMemoryDrive()
    private let folder: String
    private let a: Device
    private let b: Device

    init() throws {
        folder = drive.makeFolder()
        a = try Device(drive)
        b = try Device(drive)
        let (engine, folder) = (b.sync, folder)
        b.library.fetchMadeTranscripts { try await engine.fetchTranscript(of: $0, folderID: folder) }
    }

    private var transcriptFile: String { DigestFiles.transcriptName(of: Self.episode) }

    @discardableResult
    private func run(_ device: Device) async throws -> SyncReport {
        try await device.sync.sync(folderID: folder, mode: .sync, approvals: [])
    }

    private func transcripts(_ device: Device) throws -> [EpisodeTranscript] {
        try device.fixture.read { try $0.fetch(FetchDescriptor<EpisodeTranscript>()) }
    }

    @Test("a transcript's file is named as the contract says")
    func fileName() throws {
        let vectors = try #require(
            try StrictJSONParser.parse(RepoRoot.bytes("schema/fixtures/ids/transcript-file.json"))
                .objectValue?.array("vectors")
        ).compactMap(\.objectValue)
        #expect(!vectors.isEmpty)
        for vector in vectors {
            let ref = try #require(SyncRecords.ref(vector))
            #expect(DigestFiles.transcriptName(of: ref) == vector.string("file"))
        }
    }

    @Test("a digest comes back as it was kept")
    func roundTrip() async throws {
        try await a.library.saveDigest(Self.digest, transcript: Self.said, of: Self.episode)
        var kept = Self.digest
        kept.hasTranscript = true
        #expect(await a.library.digest(of: Self.episode) == kept)
        #expect(await a.library.transcript(of: Self.episode) == .found(Self.said))
    }

    @Test("the other device has the digest at once, and the transcript when it is opened")
    func otherDevice() async throws {
        try await a.library.saveDigest(Self.digest, transcript: Self.said, of: Self.episode)
        let report = try await run(a)
        #expect(report.uploaded.contains("digests.json") && report.uploaded.contains(transcriptFile))
        let bytes = try #require(drive.read(folder, transcriptFile))
        #expect(Validator.validate(.transcripts, bytes: bytes, checkCanonical: true).outcome == .valid)

        try await run(b)
        #expect(await b.library.digest(of: Self.episode)?.summary == Self.digest.summary)
        #expect(await b.library.digest(of: Self.episode)?.ads == Self.digest.ads)
        #expect(try transcripts(b).map(\.paragraphs) == [nil])  // known of, not fetched
        #expect(await b.library.transcript(of: Self.episode) == .found(Self.said))
        #expect(try transcripts(b).first?.paragraphs != nil)
    }

    @Test("a transcript is sent once, and again when it was made again")
    func sentOnce() async throws {
        try await a.library.saveDigest(Self.digest, transcript: Self.said, of: Self.episode)
        try await run(a)
        #expect(try await run(a).uploaded.isEmpty)
        try await run(b)
        _ = await b.library.transcript(of: Self.episode)

        a.clock.advance(minutes: 1)
        let better = [TranscriptParagraph(startMs: 0, speaker: nil, text: "Better.")]
        try await a.library.saveDigest(Self.digest, transcript: better, of: Self.episode)
        #expect(try await run(a).uploaded.contains(transcriptFile))
        try await run(b)
        #expect(await b.library.transcript(of: Self.episode) == .found(better))
    }

    @Test("a removed digest goes everywhere, with its transcript and its file")
    func removed() async throws {
        try await a.library.saveDigest(Self.digest, transcript: Self.said, of: Self.episode)
        try await run(a)
        try await run(b)
        a.clock.advance(minutes: 1)
        try await a.library.removeDigest(of: Self.episode)
        try await run(a)
        try await run(b)
        #expect(await b.library.digest(of: Self.episode) == nil)
        #expect(try transcripts(a).isEmpty && transcripts(b).isEmpty)
        #expect(drive.read(folder, transcriptFile) == nil)
        // Made again, it is back on both.
        a.clock.advance(minutes: 1)
        try await a.library.saveDigest(Self.digest, transcript: Self.said, of: Self.episode)
        try await run(a)
        try await run(b)
        #expect(await b.library.transcript(of: Self.episode) == .found(Self.said))
    }

    @Test("what a newer Sonic put in a digest is still there after a sync here")
    func unknownFields() async throws {
        drive.write(
            folder, "digests.json",
            """
            {"schemaVersion": 1, "updatedAt": "2026-12-19T10:00:00.000Z", "generatedBy": "sonic-mac/9.0.0",
             "digests": [{"podcastId": "\(Self.show)", "episodeGuid": "ep-9", "audioMs": 5000, "chapters": [],
                          "ads": [], "changedAt": "2026-12-19T10:00:00.000Z", "mood": "calm"}], "removed": []}
            """)
        try await a.library.saveDigest(Self.digest, transcript: [], of: Self.episode)
        try await run(a)
        let records = try #require(
            try drive.read(folder, "digests.json").flatMap { try StrictJSONParser.parse($0).objectValue }?
                .array("digests")
        ).compactMap(\.objectValue)
        #expect(records.count == 2)
        #expect(records.first { $0.string("episodeGuid") == "ep-9" }?.string("mood") == "calm")
    }

    @Test("the publisher's transcript stays, and is not sent anywhere")
    func publishers() async throws {
        let publishers = "https://e.com/a.vtt"
        try a.fixture.write {
            $0.insert(EpisodeTranscript(showID: Self.show, episodeGuid: "ep-1", url: publishers))
        }
        try await a.library.saveDigest(Self.digest, transcript: Self.said, of: Self.episode)
        #expect(try transcripts(a).map(\.url) == [publishers])
        #expect(await a.library.digest(of: Self.episode)?.hasTranscript == false)
        #expect(try await run(a).uploaded.contains(transcriptFile) == false)
    }

    @Test("a refresh and an unfollow leave a transcript that Sonic made")
    func outlivesFeed() async throws {
        let feedURL = "https://feeds.example.com/a.xml"
        a.fixture.transport.serve(
            feedURL,
            Array(
                """
                <?xml version="1.0"?><rss version="2.0"><channel><title>Show</title>\
                <item><guid>a</guid><title>A</title></item></channel></rss>
                """.utf8))
        guard case .followed(let id, _) = await a.library.follow(feedURL) else { throw CancellationError() }
        let ref = EpisodeRef(showID: id, guid: "a")
        try await a.library.saveDigest(Self.digest, transcript: Self.said, of: ref)
        _ = await a.library.refresh(id)
        #expect(await a.library.transcript(of: ref) == .found(Self.said))
        try await a.library.unfollow(id)
        #expect(await a.library.transcript(of: ref) == .found(Self.said))
    }

    @Test("a library of version 6 opens with everything in it")
    func migration() throws {
        let store = FileManager.default.temporaryDirectory.appending(path: "sonic-v6-\(UUID().uuidString).store")
        defer { try? FileManager.default.removeItem(at: store) }
        do {
            let old = try ModelContainer.library(.file(store), schema: LibrarySchemaV6.self, migrationPlan: nil)
            let context = ModelContext(old)
            context.insert(EpisodeTranscript(showID: "s", episodeGuid: "a", url: "https://e.com/a.vtt"))
            try context.save()
        }
        let context = ModelContext(try ModelContainer.library(.file(store)))
        #expect(try context.fetch(FetchDescriptor<EpisodeTranscript>()).map(\.url) == ["https://e.com/a.vtt"])
        #expect(try context.fetchCount(FetchDescriptor<DigestRecord>()) == 0)
    }
}
