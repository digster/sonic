import Foundation
import SonicModel
import SwiftData
import Testing

@testable import SonicLibrary

/// Transcripts from the feed to the page: chosen, fetched once, kept, and gone
/// with their show. The same cases as the phone's `TranscriptRepositoryTest`.
@Suite("Transcripts")
struct TranscriptTests {
    let fixture: Fixture
    private let feedURL = "https://feeds.example.com/a.xml"

    init() throws { fixture = try Fixture() }

    private func feed(_ urls: String...) -> [UInt8] {
        let named = urls.map { #"<podcast:transcript url="\#($0)" type="text/plain"/>"# }.joined()
        return Array(
            """
            <?xml version="1.0"?><rss version="2.0" xmlns:podcast="https://podcastindex.org/namespace/1.0">\
            <channel><title>Show</title><item><guid>a</guid><title>A</title>\(named)</item></channel></rss>
            """.utf8)
    }

    private func follow(_ feed: [UInt8]) async throws -> EpisodeRef {
        fixture.transport.serve(feedURL, feed)
        guard case .followed(let showID, _) = await fixture.library.follow(feedURL) else { throw CancellationError() }
        return EpisodeRef(showID: showID, guid: "a")
    }

    private func rows() throws -> [EpisodeTranscript] {
        try fixture.read { try $0.fetch(FetchDescriptor<EpisodeTranscript>()) }
    }

    @Test("a transcript is fetched when it is opened, and kept")
    func fetchedOnce() async throws {
        let ref = try await follow(feed("https://e.com/a.txt"))
        #expect(try rows().map(\.url) == ["https://e.com/a.txt"])
        fixture.transport.serve(
            "https://e.com/a.txt",
            Array("00:01\nAda: Hello.\n\n00:02\nBen: Hi.\n\n00:03\nAda: So.\n\n00:04\nBen: Yes.".utf8))
        guard case .found(let paragraphs) = await fixture.library.transcript(of: ref) else {
            Issue.record("no transcript")
            return
        }
        #expect(paragraphs.count == 4)
        #expect(paragraphs.first == TranscriptParagraph(startMs: 1000, speaker: "Ada", text: "Hello."))
        #expect(await fixture.library.transcript(of: ref) == .found(paragraphs))
        #expect(fixture.transport.requests.filter { $0.url == "https://e.com/a.txt" }.count == 1)
    }

    @Test("when the feed names another file, that one is read")
    func anotherFile() async throws {
        let ref = try await follow(feed("https://e.com/a.txt"))
        fixture.transport.serve("https://e.com/a.txt", Array("First.".utf8))
        fixture.transport.serve("https://e.com/b.txt", Array("Corrected.".utf8))
        _ = await fixture.library.transcript(of: ref)
        fixture.transport.serve(feedURL, feed("https://e.com/b.txt"))
        _ = await fixture.library.refresh(ref.showID)
        #expect(
            await fixture.library.transcript(of: ref)
                == .found([TranscriptParagraph(startMs: nil, speaker: nil, text: "Corrected.")]))
    }

    @Test("one that the feed no longer names is gone")
    func takenAway() async throws {
        let ref = try await follow(feed("https://e.com/a.txt"))
        fixture.transport.serve(feedURL, feed())
        _ = await fixture.library.refresh(ref.showID)
        #expect(try rows().isEmpty)
        #expect(await fixture.library.transcript(of: ref) == .missing)
    }

    @Test("a server that fails is asked again the next time, an empty file is none")
    func failure() async throws {
        let ref = try await follow(feed("https://e.com/a.txt"))
        #expect(await fixture.library.transcript(of: ref) == .failed("the server answered 404"))
        fixture.transport.serve("https://e.com/a.txt", Array("  ".utf8))
        #expect(await fixture.library.transcript(of: ref) == .missing)
    }

    @Test("unfollowing a show lets its transcripts go")
    func unfollowed() async throws {
        let ref = try await follow(feed("https://e.com/a.txt"))
        try await fixture.library.unfollow(ref.showID)
        #expect(try rows().isEmpty)
    }

    @Test("the paragraph being said is the last that has started")
    func position() {
        let paragraphs = [5000, 9000, 12000].map { TranscriptParagraph(startMs: $0, speaker: nil, text: "x") }
        #expect(paragraphs.index(at: 4.999) == nil)
        #expect(paragraphs.index(at: 5) == 0)
        #expect(paragraphs.index(at: 11.999) == 1)
        #expect(paragraphs.index(at: 99) == 2)
        #expect([TranscriptParagraph(startMs: nil, speaker: nil, text: "x")].index(at: 1) == nil)
    }

    @Test("a library of version 4 opens with everything in it")
    func migration() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "sonic-migration-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = folder.appending(path: "Sonic.store")
        do {
            let v4 = try ModelContainer.library(.file(store), schema: LibrarySchemaV4.self, migrationPlan: nil)
            let context = ModelContext(v4)
            let show = Show(showID: "s", feedURL: feedURL, subscribedAt: 1, changedAt: 7)
            show.etag = "1"
            show.lastModified = "Tue, 15 Dec 2026"
            context.insert(show)
            let episode = Episode(showID: "s", guid: "a", firstSeenAt: 1, publishedAt: 1)
            context.insert(episode)
            episode.show = show
            context.insert(
                Bookmark(bookmarkID: "b", showID: "s", episodeGuid: "a", positionSec: 1, createdAt: 1, changedAt: 1))
            try context.save()
        }
        let context = ModelContext(try ModelContainer.library(.file(store)))
        let show = try #require(try context.fetch(FetchDescriptor<Show>()).first)
        #expect(show.etag == "1" && show.changedAt == 7)
        #expect(show.episodes.map(\.guid) == ["a"])
        #expect(try context.fetch(FetchDescriptor<Bookmark>()).count == 1)
    }

    @Test("a library of version 1 still opens, all the way")
    func migrationFromTheFirst() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "sonic-migration-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = folder.appending(path: "Sonic.store")
        do {
            let v1 = try ModelContainer.library(.file(store), schema: LibrarySchemaV1.self, migrationPlan: nil)
            let context = ModelContext(v1)
            context.insert(Show(showID: "s", feedURL: feedURL, subscribedAt: 1, changedAt: 7))
            try context.save()
        }
        let context = ModelContext(try ModelContainer.library(.file(store)))
        #expect(try context.fetch(FetchDescriptor<Show>()).map(\.changedAt) == [7])
    }
}
