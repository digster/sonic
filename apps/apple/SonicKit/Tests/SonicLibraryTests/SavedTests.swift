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

    @Test("saving several keeps their order, and leaves those already saved alone")
    func saveSeveral() async throws {
        let fixture = try await followed()
        try await fixture.library.setSaved(ref("b"), true)
        let first = try #require(try saved(fixture).first?.savedAt)
        fixture.clock.advance(minutes: 1)
        // Listed twice, one saved already, and one the library never had.
        try await fixture.library.setSaved([ref("a"), ref("b"), ref("gone"), ref("a")], true)

        let records = try saved(fixture)
        #expect(records.map(\.episodeGuid) == ["a", "gone", "b"])
        #expect(records.map(\.savedAt) == [fixture.now, fixture.now - 1, first])
        // The change is now, whatever the place in the list: an older marker must not win.
        #expect(records.map(\.changedAt) == [fixture.now, fixture.now, first])
        #expect(records.first?.title == "Episode a")
    }

    @Test("unsaving several marks each, and only those that were saved")
    func unsaveSeveral() async throws {
        let fixture = try await followed()
        try await fixture.library.setSaved([ref("a"), ref("b")], true)
        fixture.clock.advance(minutes: 1)
        try await fixture.library.setSaved([ref("a"), ref("gone")], false)
        #expect(try saved(fixture).map(\.episodeGuid) == ["b"])
        #expect(try fixture.removals().map(\.key2) == ["a"])
        // Saving them again clears the marker.
        try await fixture.library.setSaved([ref("a"), ref("b")], true)
        #expect(try fixture.removals().isEmpty)
        #expect(try saved(fixture).map(\.episodeGuid) == ["a", "b"])
    }

    @Test("a playlist's episodes are saved in its order")
    func savePlaylist() async throws {
        let fixture = try await followed()
        let id = try await fixture.library.createPlaylist(named: "Commute", adding: [ref("b"), ref("a")])
        try await fixture.library.savePlaylistEpisodes(id)
        #expect(try saved(fixture).map(\.episodeGuid) == ["b", "a"])
        try await fixture.library.savePlaylistEpisodes("no such playlist")
        #expect(try saved(fixture).count == 2)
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

    @Test("a list's lookup keeps apart two shows whose episodes share a key, and keys that only look alike")
    func index() async throws {
        let otherURL = "https://feeds.example.com/paper"
        let other = PodcastID.of(feedURL: otherURL).value
        let fixture = try await followed()
        fixture.transport.serve(
            otherURL, rss(title: "Paper Rockets", items: [Item("a", title: "Other a"), Item("caf\u{E9}")]))
        _ = await fixture.library.follow(otherURL)
        try await fixture.library.setPlayed(EpisodeRef(showID: other, guid: "a"), true)
        try await fixture.library.setSaved(ref("a"), true)
        let stranger = EpisodeRef(showID: "9b024349-ccf0-5f69-a609-6b82873eab3c", guid: "a")
        try await fixture.library.createPlaylist(named: "Mix", adding: [stranger, ref("b")])

        try fixture.read { context in
            let guids = ["a", "b", "cafe\u{301}"]
            let index = EpisodeIndex(
                episodes: try context.fetch(Episode.withGuids(guids)),
                shows: try context.fetch(FetchDescriptor<Show>()),
                progress: try context.fetch(ListeningProgress.withGuids(guids)),
                items: try context.fetch(PlaylistItem.withGuids(guids)),
                saved: try context.fetch(SavedEpisode.withGuids(guids)))

            let mine = try #require(index.summary(ref("a")))
            #expect(mine.title == "Episode a" && mine.showTitle == "Copper Hour" && mine.state == .unplayed)
            let theirs = try #require(index.summary(EpisodeRef(showID: other, guid: "a")))
            #expect(theirs.title == "Other a" && theirs.showTitle == "Paper Rockets" && theirs.state == .played)
            #expect(index.isSaved(ref("a")) && !index.isSaved(EpisodeRef(showID: other, guid: "a")))
            #expect(index.episode(ref("b"))?.title == "Episode b")

            // In a playlist, but nothing is known of it beyond its key.
            let bare = try #require(index.summary(stranger))
            #expect(bare.title == nil && !bare.hasAudio && !bare.isFollowed)
            // Canonically equal to the library's "café", but another key.
            #expect(index.summary(EpisodeRef(showID: other, guid: "cafe\u{301}")) == nil)
            #expect(index.summary(ref("zz")) == nil)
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
