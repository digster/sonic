import Foundation
import SonicModel
import SonicTestSupport
import SwiftData
import Testing

@testable import SonicLibrary

/// Manual playlists and playlist files, by the phone's rules
/// (`PlaylistRepositoryTest`).
@Suite("Playlists")
struct PlaylistTests {
    let feedURL = "https://feeds.example.com/copper"
    var showID: String { PodcastID.of(feedURL: feedURL).value }
    /// A show nobody follows here.
    let stranger = "9b024349-ccf0-5f69-a609-6b82873eab3c"
    let commute = "6f1c2d3e-4a5b-4c6d-8e7f-901a2b3c4d5e"

    private func followed() async throws -> Fixture {
        let fixture = try Fixture()
        fixture.transport.serve(feedURL, rss(items: [Item("a"), Item("b", daysAgo: 2), Item("c", daysAgo: 3)]))
        _ = await fixture.library.follow(feedURL)
        return fixture
    }

    private func ref(_ guid: String) -> EpisodeRef { EpisodeRef(showID: showID, guid: guid) }

    // MARK: - Making and changing playlists

    @Test("a playlist from another app keeps its source and what came with its episodes, each once")
    func fromAnotherApp() async throws {
        let fixture = try Fixture()
        let details = EpisodeCache(
            title: "The bell", showTitle: "Copper Hour", feedURL: feedURL,
            enclosureURL: "https://cdn.example.com/a.mp3",
            publishedAt: 1, durationSec: 60)
        let episodes = [
            PlaylistEpisode(EpisodeRef(showID: stranger, guid: "b"), details: details),
            PlaylistEpisode(EpisodeRef(showID: stranger, guid: "a"), details: EpisodeCache(title: "Another")),
            PlaylistEpisode(EpisodeRef(showID: stranger, guid: "b"), details: EpisodeCache()),
        ]
        let made = try await fixture.library.createPlaylist(named: " Spotify ", source: "spotify", holding: episodes)
        #expect(made.name == "Spotify")
        #expect(made.episodeCount == 2)
        let playlist = try #require(try fixture.playlist(made.id))
        #expect(playlist.source == "spotify")
        #expect(playlist.changedAt == TestClock.start.millisecondsSinceEpoch)
        let items = try fixture.items(made.id)
        #expect(items.map(\.episodeGuid) == ["b", "a"])
        #expect(items.first?.cache == details)
        await #expect(throws: InvalidPlaylistName.self) {
            try await fixture.library.createPlaylist(named: " ", source: "spotify", holding: episodes)
        }
    }

    @Test("create, rename and delete, each stamped, with a removal marker on delete")
    func lifecycle() async throws {
        let fixture = try await followed()
        let library = fixture.library
        let id = try await library.createPlaylist(named: "  Commute ")
        var playlist = try #require(try fixture.playlist(id))
        #expect(playlist.name == "Commute")
        #expect(playlist.createdAt == TestClock.start.millisecondsSinceEpoch)
        #expect(playlist.source == nil)
        #expect(UUID(uuidString: id) != nil && id == id.lowercased())

        fixture.clock.advance(minutes: 1)
        try await library.renamePlaylist(id, to: "Morning")
        let renamedAt = fixture.now
        fixture.clock.advance(minutes: 1)
        try await library.renamePlaylist(id, to: "Morning ")  // the same name is no change
        playlist = try #require(try fixture.playlist(id))
        #expect(playlist.name == "Morning")
        #expect(playlist.changedAt == renamedAt)

        try await library.addToPlaylist(id, [ref("a")])
        try await library.deletePlaylist(id)
        #expect(try fixture.playlist(id) == nil)
        #expect(try fixture.items(id).isEmpty)
        let markers = try fixture.removals().filter { $0.kind == "playlists" }
        #expect(markers.map(\.key1) == [id])
        #expect(markers.map(\.removedAt) == [fixture.now])
        #expect(try fixture.episodes(showID).count == 3)  // its episodes stay in the library
    }

    @Test(
        "names follow the contract",
        arguments: [
            ("   ", nil), ("", nil), (" Mix\n", "Mix"),
            (String(repeating: "x", count: 200), String(repeating: "x", count: 200)),
            (String(repeating: "x", count: 201), nil),
            // Code points, not Characters: a family emoji is seven.
            (String(repeating: "👨‍👩‍👧‍👦", count: 28), String(repeating: "👨‍👩‍👧‍👦", count: 28)),
            (String(repeating: "👨‍👩‍👧‍👦", count: 29), nil),
        ] as [(String, String?)])
    func names(name: String, expected: String?) {
        #expect(PlaylistName.cleaned(name) == expected)
    }

    @Test("a refused name creates and changes nothing")
    func refusedName() async throws {
        let fixture = try await followed()
        await #expect(throws: InvalidPlaylistName.self) { try await fixture.library.createPlaylist(named: " ") }
        let id = try await fixture.library.createPlaylist(named: "Mix")
        await #expect(throws: InvalidPlaylistName.self) { try await fixture.library.renamePlaylist(id, to: "") }
        #expect(try fixture.playlist(id)?.name == "Mix")
    }

    @Test("episodes are added once, reordered and removed, and only a change stamps the playlist")
    func items() async throws {
        let fixture = try await followed()
        let library = fixture.library
        let id = try await library.createPlaylist(named: "Mix", adding: [ref("a"), ref("b"), ref("a")])
        #expect(try fixture.guids(id) == ["a", "b"])
        #expect(try await library.addToPlaylist(id, [ref("a"), ref("c")]) == 1)
        #expect(try fixture.guids(id) == ["a", "b", "c"])

        // The library's details are kept with the item, for other devices.
        let item = try #require(try fixture.items(id).first)
        #expect(item.title == "Episode a")
        #expect(item.showTitle == "Copper Hour")
        #expect(item.feedURL == feedURL)
        #expect(item.enclosureURL == "https://cdn.example.com/a.mp3")
        #expect(item.durationSec == 2700)
        #expect(item.publishedAt == TestClock.start.adding(days: -1).millisecondsSinceEpoch)

        fixture.clock.advance(minutes: 1)
        #expect(try await library.addToPlaylist(id, [ref("b")]) == 0)
        try await library.removeFromPlaylist(id, [ref("zz")])
        try await library.reorderPlaylist(id, as: [ref("a"), ref("b"), ref("c")])
        #expect(try fixture.playlist(id)?.changedAt == TestClock.start.millisecondsSinceEpoch)

        try await library.reorderPlaylist(id, as: [ref("c"), ref("a")])
        #expect(try fixture.guids(id) == ["c", "a", "b"])  // b, left out, stays at the end
        #expect(try fixture.items(id).map(\.position) == [0, 1, 2])
        #expect(try fixture.playlist(id)?.changedAt == fixture.now)

        fixture.clock.advance(minutes: 1)
        try await library.removeFromPlaylist(id, [ref("a"), ref("c")])
        #expect(try fixture.guids(id) == ["b"])
        #expect(try fixture.items(id).map(\.position) == [0])
        #expect(try fixture.playlist(id)?.changedAt == fixture.now)
    }

    @Test("adding to a playlist that is gone adds nothing")
    func goneAlready() async throws {
        let fixture = try await followed()
        #expect(try await fixture.library.addToPlaylist("gone", [ref("a")]) == 0)
        #expect(try fixture.items("gone").isEmpty)
    }

    @Test(
        "a drag's order keeps what it does not name and ignores what is gone",
        arguments: [
            (["c", "a", "b"], ["c", "a", "b"]),
            (["b"], ["b", "a", "c"]),
            (["zz", "c", "c", "a"], ["c", "a", "b"]),
            ([], ["a", "b", "c"]),
        ])
    func reorder(wanted: [String], expected: [String]) {
        #expect(PlaylistOrder.reorder(["a", "b", "c"].map(ref), as: wanted.map(ref)) == expected.map(ref))
    }

    @Test("playlists list by name as people read them")
    func sorting() async throws {
        let fixture = try Fixture()
        for name in ["zebra", "Mix 10", "mix 2"] { try await fixture.library.createPlaylist(named: name) }
        let sorted = try fixture.read { Playlist.byName(try $0.fetch(FetchDescriptor<Playlist>())).map(\.name) }
        #expect(sorted == ["mix 2", "Mix 10", "zebra"])
    }

    // MARK: - Playing through

    @Test("a playlist plays its episodes with audio, from the start or from one of them")
    func playable() async throws {
        let fixture = try await followed()
        _ = try await fixture.library.importPlaylists(playlistFile())
        let news = EpisodeRef(showID: stranger, guid: "news-1")
        #expect(await fixture.library.playableEpisodes(ofPlaylist: commute) == [news, ref("a")])
        #expect(await fixture.library.playableEpisodes(ofPlaylist: commute, from: ref("a")) == [ref("a")])
        #expect(await fixture.library.playableEpisodes(ofPlaylist: "none").isEmpty)
    }

    // MARK: - Playlist files

    /// One Spotify playlist: an episode of a show not followed, one the library
    /// has, and one nobody knows the audio of.
    private func playlistFile(
        changedAt: String = "2026-12-16T07:00:00.000Z", schemaVersion: Int = 1, lastItem: String? = nil
    ) -> Data {
        let gone = #"{ "episodeGuid": "gone", "podcastId": "\#(stranger)", "title": "No audio known" }"#
        return Data(
            """
            {
              "generatedBy": "sonic-tools/0.1.0",
              "playlists": [
                {
                  "changedAt": "\(changedAt)",
                  "createdAt": "2026-12-01T07:00:00.000Z",
                  "id": "\(commute)",
                  "items": [
                    {
                      "durationSec": 1520,
                      "enclosureUrl": "https://media.example.com/news.mp3",
                      "episodeGuid": "news-1",
                      "feedUrl": "https://feeds.example.com/news",
                      "podcastId": "\(stranger)",
                      "podcastTitle": "Podnews",
                      "publishedAt": "2026-12-15T05:00:00.000Z",
                      "title": "Monday's news",
                      "x-rating": 5
                    },
                    { "episodeGuid": "a", "podcastId": "\(showID)" },
                    \(lastItem ?? gone)
                  ],
                  "name": "Commute",
                  "source": "spotify",
                  "x-colour": "teal"
                }
              ],
              "removed": [{ "id": "3c1d6b8e-7f2a-5e4b-9c0d-1a2b3c4d5e6f", "removedAt": "2026-12-05T18:00:00.000Z" }],
              "schemaVersion": \(schemaVersion),
              "updatedAt": "2026-12-18T18:03:00.000Z"
            }
            """.utf8)
    }

    @Test("an imported playlist keeps its id, cached details and unknown fields, and its episodes play")
    func importFile() async throws {
        let fixture = try await followed()
        let result = try await fixture.library.importPlaylists(playlistFile())
        #expect(
            result == .imported(added: [ImportedPlaylist(id: commute, name: "Commute", episodeCount: 3)], unchanged: 0))

        let playlist = try #require(try fixture.playlist(commute))
        #expect(playlist.name == "Commute")
        #expect(playlist.source == "spotify")
        #expect(playlist.createdAt == Instant(year: 2026, month: 12, day: 1, hour: 7)?.millisecondsSinceEpoch)
        #expect(playlist.changedAt == fixture.now)  // the import is this Mac's newest change
        #expect(playlist.extrasJSON == "{\n  \"x-colour\": \"teal\"\n}")
        let items = try fixture.items(commute)
        #expect(items.map(\.episodeGuid) == ["news-1", "a", "gone"])
        #expect(items[0].extrasJSON == "{\n  \"x-rating\": 5\n}")
        #expect(items[1].extrasJSON == nil)
        // The file's removals are not applied: an import only adds.
        #expect(try fixture.removals().isEmpty)

        // Not followed: the cached details play.
        let news = try #require(await fixture.library.playable(items[0].ref))
        #expect(news.audioURL == URL(string: "https://media.example.com/news.mp3"))
        #expect(news.title == "Monday's news")
        #expect(news.showTitle == "Podnews")
        #expect(news.durationSec == 1520)
        // Followed: the library's own copy does.
        #expect(await fixture.library.playable(items[1].ref)?.title == "Episode a")
        #expect(await fixture.library.playable(items[2].ref) == nil)
    }

    @Test("an episode of a show not followed keeps its place, downloads, and moves between playlists")
    func strangers() async throws {
        let fixture = try await followed()
        let library = fixture.library
        _ = try await library.importPlaylists(playlistFile())
        let news = EpisodeRef(showID: stranger, guid: "news-1")

        try await library.setPlayed(news, true)
        #expect(try fixture.progress().first?.durationSec == 1520)
        try await library.saveProgress(news, positionSec: 60, durationSec: 1525, played: false)
        #expect(await library.playable(news)?.resumeAtSec == 60)

        let job = try #require(await library.requestDownload(news))
        #expect(job.url == URL(string: "https://media.example.com/news.mp3"))

        // Its details go along to another playlist, the feed address included.
        let mix = try await library.createPlaylist(named: "Mix", adding: [news])
        let item = try #require(try fixture.items(mix).first)
        #expect(item.title == "Monday's news")
        #expect(item.feedURL == "https://feeds.example.com/news")
        // Its place stays when the playlist it came with is deleted.
        try await library.deletePlaylist(commute)
        #expect(await library.playable(news)?.resumeAtSec == 60)
    }

    @Test("importing again changes nothing, unless the file is newer")
    func importAgain() async throws {
        let fixture = try await followed()
        let library = fixture.library
        _ = try await library.importPlaylists(playlistFile())
        try await library.renamePlaylist(commute, to: "Mine now")
        #expect(try await library.importPlaylists(playlistFile()) == .imported(added: [], unchanged: 1))
        #expect(try fixture.playlist(commute)?.name == "Mine now")

        // A file edited after this copy replaces it, items and all.
        try await library.reorderPlaylist(commute, as: [ref("a")])
        let swapped = #"{ "episodeGuid": "b", "podcastId": "\#(showID)" }"#
        let newer = playlistFile(changedAt: "2030-01-01T00:00:00.000Z", lastItem: swapped)
        guard case .imported(let added, 0) = try await library.importPlaylists(newer) else {
            Issue.record("not imported")
            return
        }
        #expect(added.map(\.name) == ["Commute"])
        #expect(try fixture.playlist(commute)?.name == "Commute")
        #expect(try fixture.guids(commute) == ["news-1", "a", "b"])
        #expect(try fixture.items(commute).map(\.position) == [0, 1, 2])
    }

    @Test("a deleted playlist comes back when imported, and its marker goes")
    func importDeleted() async throws {
        let fixture = try await followed()
        _ = try await fixture.library.importPlaylists(playlistFile())
        try await fixture.library.deletePlaylist(commute)
        #expect(try fixture.removals().count == 1)
        _ = try await fixture.library.importPlaylists(playlistFile())
        #expect(try fixture.items(commute).count == 3)
        #expect(try fixture.removals().isEmpty)
    }

    @Test("files that are not playlists, or are from a newer Sonic, are refused untouched")
    func importRefused() async throws {
        let fixture = try await followed()
        let repeated = #"{ "episodeGuid": "a", "podcastId": "\#(showID)" }"#
        for data in [Data("not json".utf8), Data("{}".utf8), Data(), playlistFile(lastItem: repeated)] {
            guard case .rejected = try await fixture.library.importPlaylists(data) else {
                Issue.record("accepted")
                continue
            }
        }
        #expect(try await fixture.library.importPlaylists(playlistFile(schemaVersion: 2)) == .newer)
        #expect(try fixture.read { try $0.fetchCount(FetchDescriptor<Playlist>()) } == 0)
        #expect(try fixture.read { try $0.fetchCount(FetchDescriptor<PlaylistItem>()) } == 0)
    }

    @Test("a length too large for the database is left out, not a crash")
    func importHugeDuration() async throws {
        let fixture = try await followed()
        let huge = #"{ "durationSec": 1e300, "episodeGuid": "long", "podcastId": "\#(stranger)" }"#
        _ = try await fixture.library.importPlaylists(playlistFile(lastItem: huge))
        let item = try #require(try fixture.items(commute).last)
        #expect(item.episodeGuid == "long")
        #expect(item.durationSec == nil)
    }

    @Test("the shared contract's playlist imports with its items in play order")
    func contractFile() async throws {
        let bytes = try RepoRoot.bytes("schema/fixtures/canonical/playlist-items-keep-order.json")
        let fixture = try Fixture()
        guard case .imported(let added, 0) = try await fixture.library.importPlaylists(Data(bytes)) else {
            Issue.record("not imported")
            return
        }
        // Read apart from Sonic's own reader, so the order is checked against the file.
        let file = try #require(try JSONSerialization.jsonObject(with: Data(bytes)) as? [String: Any])
        let playlists = try #require(file["playlists"] as? [[String: Any]])
        #expect(added.map(\.id) == playlists.compactMap { $0["id"] as? String })
        for playlist in playlists {
            let id = try #require(playlist["id"] as? String)
            let items = try #require(playlist["items"] as? [[String: Any]])
            #expect(try fixture.guids(id) == items.compactMap { $0["episodeGuid"] as? String })
        }
    }
}

extension Fixture {
    var now: Int64 { clock.now().millisecondsSinceEpoch }

    func playlist(_ id: String) throws -> Playlist? {
        try read { try $0.fetch(Playlist.withID(id)).first }
    }

    func items(_ id: String) throws -> [PlaylistItem] {
        try read { try $0.fetch(PlaylistItem.ofPlaylist(id)) }
    }

    func guids(_ id: String) throws -> [String] { try items(id).map(\.episodeGuid) }
}
