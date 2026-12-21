import Foundation
import SonicModel
import SwiftData
import Testing

@testable import SonicLibrary

/// Saved episodes, by the phone's rules (`SavedRepositoryTest`), and what lists
/// show of an episode known by its key.
@Suite("Saved episodes")
struct SavedTests {
    let feedURL = "https://feeds.example.com/copper"
    var showID: String { PodcastID.of(feedURL: feedURL).value }

    private func followed() async throws -> Fixture {
        let fixture = try Fixture()
        fixture.transport.serve(feedURL, rss(items: [Item("a"), Item("b", daysAgo: 2)]))
        _ = await fixture.library.follow(feedURL)
        return fixture
    }

    private func ref(_ guid: String) -> EpisodeRef { EpisodeRef(showID: showID, guid: guid) }

    private func saved(_ fixture: Fixture) throws -> [SavedEpisode] {
        try fixture.read { try $0.fetch(SavedEpisode.all()) }
    }

    @Test("saving stamps the record and keeps the episode's details; saving again changes nothing")
    func save() async throws {
        let fixture = try await followed()
        try await fixture.library.setSaved(ref("a"), true)
        fixture.clock.advance(minutes: 1)
        try await fixture.library.setSaved(ref("a"), true)

        let record = try #require(try saved(fixture).first)
        #expect(try saved(fixture).count == 1)
        #expect(record.savedAt == TestClock.start.millisecondsSinceEpoch)
        #expect(record.changedAt == TestClock.start.millisecondsSinceEpoch)
        #expect(
            record.cache
                == EpisodeCache(
                    title: "Episode a", showTitle: "Copper Hour", feedURL: feedURL,
                    enclosureURL: "https://cdn.example.com/a.mp3",
                    publishedAt: TestClock.start.adding(days: -1).millisecondsSinceEpoch, durationSec: 2700))
    }

    @Test("unsaving leaves a removal marker, and saving again clears it")
    func unsave() async throws {
        let fixture = try await followed()
        try await fixture.library.setSaved(ref("a"), true)
        fixture.clock.advance(minutes: 1)
        try await fixture.library.setSaved(ref("a"), false)
        #expect(try saved(fixture).isEmpty)
        let marker = try #require(try fixture.removals().first)
        #expect(marker.kind == "saved")
        #expect(marker.key1 == showID)
        #expect(marker.key2 == "a")
        #expect(marker.removedAt == fixture.now)

        fixture.clock.advance(minutes: 1)
        try await fixture.library.setSaved(ref("a"), false)  // not saved: nothing to mark
        #expect(try fixture.removals().map(\.removedAt) == [marker.removedAt])
        try await fixture.library.setSaved(ref("a"), true)
        #expect(try fixture.removals().isEmpty)
    }

    @Test("the list is newest saved first")
    func order() async throws {
        let fixture = try await followed()
        try await fixture.library.setSaved(ref("a"), true)
        fixture.clock.advance(minutes: 1)
        try await fixture.library.setSaved(ref("b"), true)
        #expect(try saved(fixture).map(\.episodeGuid) == ["b", "a"])
    }

    @Test("a saved episode outlives unfollowing its show: it still plays, from its cached details")
    func unfollowed() async throws {
        let fixture = try await followed()
        try await fixture.library.setSaved(ref("a"), true)
        try await fixture.library.unfollow(showID)

        let playable = try #require(await fixture.library.playable(ref("a")))
        #expect(playable.title == "Episode a")
        #expect(playable.showTitle == "Copper Hour")
        #expect(playable.audioURL == URL(string: "https://cdn.example.com/a.mp3"))
        #expect(await fixture.library.playable(ref("b")) == nil)
    }

    @Test("of several cached copies, the one that knows the audio is used")
    func bestCopy() {
        let bare = EpisodeCache(title: "Bare")
        let playable = EpisodeCache(title: "Playable", enclosureURL: "https://cdn.example.com/a.mp3")
        #expect(EpisodeCache.best(of: [bare, playable]) == playable)
        #expect(EpisodeCache.best(of: [bare]) == bare)
        #expect(EpisodeCache.best(of: []) == nil)
    }

    // MARK: - What lists show

    @Test("a list shows the library's copy first, and cached details for the rest")
    func summaries() async throws {
        let fixture = try await followed()
        try await fixture.library.saveProgress(ref("a"), positionSec: 600, durationSec: 2710, played: false)
        let cached = EpisodeCache(
            title: "Older title", showTitle: "Older name", feedURL: "https://old.example.com/feed",
            enclosureURL: "https://old.example.com/a.mp3", publishedAt: 5, durationSec: 60)
        try fixture.read { context in
            let episode = try #require(try context.fetch(Episode.withKey(showID: showID, guid: "a")).first)
            let followed = EpisodeSummary(episode)
            #expect(followed.title == "Episode a")
            #expect(followed.showTitle == "Copper Hour")
            #expect(followed.durationSec == 2700)
            #expect(followed.state == .inProgress(positionSec: 600, durationSec: 2710))
            #expect(followed.isFollowed && followed.hasAudio)

            let both = EpisodeSummary(
                ref: ref("a"), episode: episode, show: episode.show, progress: episode.progress, cached: cached)
            #expect(both == followed)

            let stranger = try #require(
                EpisodeSummary(ref: ref("x"), episode: nil, show: nil, progress: nil, cached: cached))
            #expect(stranger.title == "Older title")
            #expect(stranger.showTitle == "Older name")
            #expect(stranger.feedURL == "https://old.example.com/feed")
            #expect(stranger.state == .unplayed)
            #expect(!stranger.isFollowed && stranger.hasAudio)

            #expect(EpisodeSummary(ref: ref("x"), episode: nil, show: nil, progress: nil, cached: nil) == nil)
        }
    }

    // MARK: - Moving the store to version 3

    @Test("a version 2 store moves to version 3 and keeps everything")
    func migration() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "sonic-migration-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = folder.appending(path: "Sonic.store")

        do {
            let v2 = try ModelContainer.library(.file(store), schema: LibrarySchemaV2.self, migrationPlan: nil)
            let context = ModelContext(v2)
            let show = Show(showID: "s1", feedURL: "https://example.com/feed", subscribedAt: 1, changedAt: 2)
            context.insert(show)
            let episode = Episode(showID: "s1", guid: "e1", firstSeenAt: 3, publishedAt: 4)
            context.insert(episode)
            episode.show = show
            context.insert(QueueEntry(showID: "s1", episodeGuid: "e1", position: 0))
            try context.save()
        }

        let v3 = try ModelContainer.library(.file(store))
        let context = ModelContext(v3)
        #expect(try context.fetch(FetchDescriptor<Episode>()).first?.show?.showID == "s1")
        #expect(try context.fetch(FetchDescriptor<QueueEntry>()).map(\.episodeGuid) == ["e1"])
        context.insert(SavedEpisode(showID: "s1", episodeGuid: "e1", savedAt: 5, changedAt: 5))
        context.insert(Playlist(playlistID: "p1", name: "Mix", createdAt: 6, changedAt: 6))
        context.insert(PlaylistItem(playlistID: "p1", position: 0, showID: "s1", episodeGuid: "e1"))
        try context.save()
        #expect(try context.fetchCount(FetchDescriptor<PlaylistItem>()) == 1)
    }
}
