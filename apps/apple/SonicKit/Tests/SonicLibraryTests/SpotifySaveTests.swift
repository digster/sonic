import Foundation
import SonicModel
import SwiftData
import Testing

@testable import SonicLibrary

/// Which saved episodes Spotify is still to be told of; telling it is `SpotifySavesTests`'.
@Suite("Saved episodes for Spotify")
struct SpotifySaveTests {
    private func ref(_ guid: String) -> EpisodeRef { EpisodeRef(showID: "s", guid: guid) }

    /// An episode as sync brings it from the phone, with the details the phone kept of it.
    private func arrive(_ guid: String, savedAt: Int64?, in fixture: Fixture) throws {
        try fixture.write { context in
            let episode = SavedEpisode(showID: "s", episodeGuid: guid, savedAt: savedAt, changedAt: fixture.now)
            episode.title = "Episode \(guid)"
            episode.showTitle = "Copper Hour"
            episode.publishedAt = 1_000
            context.insert(episode)
        }
    }

    @Test("one that comes from the phone late is not missed, however old its stamp")
    func late() async throws {
        let fixture = try Fixture()
        let since = fixture.now
        fixture.clock.advance(minutes: 10)
        try arrive("mac", savedAt: fixture.now, in: fixture)
        try await fixture.library.record([SpotifySaveResult(ref: ref("mac"), spotifyID: "e1")])
        // Saved on the phone before that one, and synced after it.
        try arrive("phone", savedAt: since + 1, in: fixture)
        try arrive("before", savedAt: since - 1, in: fixture)
        try arrive("undated", savedAt: nil, in: fixture)
        #expect(
            try await fixture.library.unsentSaves(since: since) == [
                UnsentSave(
                    ref: ref("phone"), title: "Episode phone", showTitle: "Copper Hour",
                    publishedAt: Instant(millisecondsSinceEpoch: 1_000))
            ])
    }

    @Test("a show that sync brought waits for its feed; followed and unfollowed, it is forgotten")
    func follows() async throws {
        let fixture = try Fixture()
        let feed = "https://feeds.example.com/copper"
        fixture.transport.serve(feed, rss(items: (1...12).map { (day: Int) in Item("\(day)", daysAgo: day) }))
        try fixture.write {
            let show = Show(
                showID: "synced", feedURL: "https://e.com/feed", subscribedAt: fixture.now, changedAt: 1)
            show.title = "Named by the phone"
            $0.insert(show)
        }
        #expect(try await fixture.library.unsentFollows(since: 0).isEmpty)

        _ = await fixture.library.follow(feed)
        let id = PodcastID.of(feedURL: feed).value
        let follow = try #require(try await fixture.library.unsentFollows(since: fixture.now).first)
        #expect(follow.showID == id)
        #expect(follow.title == "Copper Hour")
        #expect(follow.newest.map(\.title) == (1...10).map { "Episode \($0)" }, "enough to know it by")
        #expect(try await fixture.library.unsentFollows(since: fixture.now + 1).isEmpty)

        // What was sent of episodes and of shows is kept apart: neither forgets the other's.
        try await fixture.library.setSaved(EpisodeRef(showID: id, guid: "1"), true)
        try await fixture.library.record([
            SpotifySaveResult(showID: id, spotifyID: "s1"),
            SpotifySaveResult(ref: EpisodeRef(showID: id, guid: "1"), spotifyID: "e1"),
        ])
        for _ in 1...2 {
            #expect(try await fixture.library.unsentSaves(since: 0).isEmpty)
            #expect(try await fixture.library.unsentFollows(since: 0).isEmpty)
        }
        try await fixture.library.unfollow(id)
        #expect(try await fixture.library.unsentFollows(since: 0).isEmpty)
        #expect(try fixture.read { try $0.fetch(FetchDescriptor<SpotifySave>()).map(\.isShow) } == [false])
        _ = await fixture.library.follow(feed)
        #expect(try await fixture.library.unsentFollows(since: 0).map(\.showID) == [id], "followed again")
    }

    @Test("what Spotify was told is no change for Drive")
    func local() async throws {
        let fixture = try Fixture()
        let rung = fixture.library.store.syncedChanges.count
        try await fixture.library.record([SpotifySaveResult(ref: ref("a"), spotifyID: nil)])
        try await fixture.library.forgetSpotifySaves()
        #expect(fixture.library.store.syncedChanges.count == rung)
        #expect(try fixture.read { try $0.fetchCount(FetchDescriptor<SpotifySave>()) } == 0)
    }

    @Test("a library of version 7 opens with everything in it")
    func migration() throws {
        let store = FileManager.default.temporaryDirectory.appending(path: "sonic-v7-\(UUID().uuidString).store")
        defer { try? FileManager.default.removeItem(at: store) }
        do {
            let old = try ModelContainer.library(.file(store), schema: LibrarySchemaV7.self, migrationPlan: nil)
            let context = ModelContext(old)
            context.insert(SavedEpisode(showID: "s", episodeGuid: "a", savedAt: 1, changedAt: 1))
            context.insert(DigestRecord(showID: "s", episodeGuid: "a", changedAt: 1, recordJSON: "{}"))
            try context.save()
        }
        let context = ModelContext(try ModelContainer.library(.file(store)))
        #expect(try context.fetch(FetchDescriptor<SavedEpisode>()).map(\.episodeGuid) == ["a"])
        #expect(try context.fetchCount(FetchDescriptor<DigestRecord>()) == 1)
        #expect(try context.fetchCount(FetchDescriptor<SpotifySave>()) == 0)
    }
}
