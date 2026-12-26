import Foundation
import SonicModel
import SwiftData
import Synchronization
import Testing

@testable import SonicLibrary

/// What "recents" goes by, and the sidebar's lists in the order chosen. The rule itself is
/// tested in SonicModel. The same cases as the phone's `LastHeardTest` and `LibrarySortingTest`.
@Suite("What was heard last")
struct LastHeardTests {
    let fixture: Fixture
    private let a = EpisodeRef(showID: "a", guid: "1")
    private let b = EpisodeRef(showID: "b", guid: "1")

    init() throws { fixture = try Fixture() }

    private func hear(_ ref: EpisodeRef, at time: Int64) async throws {
        try await fixture.library.recordListening(
            ref, startedAt: Instant(millisecondsSinceEpoch: time), listenedSec: 60, completed: false)
    }

    private func show(_ id: String, added: Int64, folder: String? = nil) -> Show {
        let show = Show(showID: id, feedURL: "https://feeds.example.com/\(id)", subscribedAt: added, changedAt: 9_999)
        show.title = "Show \(id)"
        show.folder = folder
        return show
    }

    @Test("a show and a playlist were heard when an episode of theirs was last begun")
    func latest() async throws {
        let both = try await fixture.library.createPlaylist(named: "Both", adding: [a, b])
        let one = try await fixture.library.createPlaylist(named: "One", adding: [a])
        let unheard = try await fixture.library.createPlaylist(
            named: "Unheard", adding: [EpisodeRef(showID: "a", guid: "2")])
        #expect(await fixture.library.lastHeard() == LastHeard())
        try await hear(a, at: 300)
        try await hear(a, at: 100)
        try await hear(b, at: 400)

        let heard = await fixture.library.lastHeard()
        #expect(heard.shows == ["a": 300, "b": 400])
        // Not by its show: another episode of it was heard.
        #expect(heard.playlists == [both: 400, one: 300])
        #expect(heard.playlists[unheard] == nil)
    }

    @Test("the episode that began last counts before the history has it, and not over what came later")
    func started() async throws {
        let list = try await fixture.library.createPlaylist(named: "Commute", adding: [a])
        try await hear(b, at: 400)
        func heard(_ time: Int64) async -> LastHeard {
            await fixture.library.lastHeard(
                with: ListeningStretch(episode: a, startedAt: time, listenedSec: 0, completed: false))
        }
        #expect(await heard(500).shows == ["a": 500, "b": 400])
        #expect(await heard(500).playlists == [list: 500])
        // Paused at noon here, then heard on the phone.
        try await hear(a, at: 900)
        #expect(await heard(500).shows["a"] == 900)
    }

    @Test("listening and a playlist's episodes are announced, a saved place and a new show are not")
    func bell() async throws {
        let rings = Mutex(0)
        fixture.library.onHeardChange { rings.withLock { $0 += 1 } }
        try await fixture.library.saveProgress(a, positionSec: 60, durationSec: 600, played: false)
        fixture.transport.serve("https://a.example.com/feed", rss(items: [Item("1")]))
        _ = await fixture.library.follow("https://a.example.com/feed")
        #expect(rings.withLock { $0 } == 0)
        try await hear(a, at: 100)
        #expect(rings.withLock { $0 } == 1)
        _ = try await fixture.library.createPlaylist(named: "Commute", adding: [a])
        #expect(rings.withLock { $0 } == 2)
    }

    @Test("shows: heard last, followed last, by title")
    func shows() async throws {
        // `changedAt` is no use of a show: moving one to a folder changes it.
        let shows = [show("a", added: 10), show("b", added: 30), show("c", added: 20)]
        try await hear(a, at: 25)
        let heard = await fixture.library.lastHeard()
        #expect(LibrarySort().shows(shows, heard).map(\.showID) == ["b", "a", "c"])
        #expect(LibrarySort(.added).shows(shows, heard).map(\.showID) == ["b", "c", "a"])
        #expect(LibrarySort(.added, reversed: true).shows(shows, heard).map(\.showID) == ["a", "c", "b"])
        #expect(LibrarySort(.alphabetical).shows(shows.reversed(), heard).map(\.showID) == ["a", "b", "c"])
        // The last one has no episodes.
        let updates: LastUpdated = ["a": 70, "c": 80]
        #expect(LibrarySort(.updated).shows(shows, heard, updates).map(\.showID) == ["c", "a", "b"])
        #expect(LibrarySort(.updated, reversed: true).shows(shows, heard, updates).map(\.showID) == ["a", "c", "b"])
    }

    @Test("playlists: changing one counts as using it, and one without a date of its own is last")
    func playlists() async throws {
        let playlists = [
            Playlist(playlistID: "1", name: "Mix 10", createdAt: 10, changedAt: 500),
            Playlist(playlistID: "2", name: "Mix 2", createdAt: 30, changedAt: 30),
            Playlist(playlistID: "3", name: "Evening", createdAt: nil, changedAt: 100),
        ]
        var heard = LastHeard()
        heard.note(playlist: "2", at: 400)
        // Longer ago than its last change.
        heard.note(playlist: "1", at: 50)
        #expect(LibrarySort().playlists(playlists, heard).map(\.playlistID) == ["1", "2", "3"])
        #expect(LibrarySort(.added).playlists(playlists, heard).map(\.playlistID) == ["2", "1", "3"])
        // By its last change alone, however lately it was heard.
        #expect(LibrarySort(.updated).playlists(playlists, heard).map(\.playlistID) == ["1", "3", "2"])
        #expect(LibrarySort(.alphabetical).playlists(playlists, heard).map(\.playlistID) == ["3", "2", "1"])
    }

    @Test("folders are listed among the shows, each as recent as the latest of its shows")
    func folders() async throws {
        let shows = [
            show("a", added: 10, folder: "Tech"), show("b", added: 20, folder: "Tech"),
            show("c", added: 15, folder: "News"), show("d", added: 90), show("e", added: 5),
        ]
        var heard = LastHeard()
        heard.note(show: "a", at: 50)
        func listed(_ sort: LibrarySort) -> [String] {
            sort.shelved(shows, heard, ["b": 7, "a": 3, "c": 9, "e": 8]).map { item in
                switch item {
                case .folder(let folder): "\(folder.name): \(folder.shows.map(\.showID).joined())"
                case .show(let show): show.showID
                }
            }
        }
        #expect(listed(LibrarySort()) == ["d", "Tech: ab", "News: c", "e"])
        #expect(listed(LibrarySort(.added)) == ["d", "Tech: ba", "News: c", "e"])
        #expect(listed(LibrarySort(.updated)) == ["News: c", "e", "Tech: ba", "d"])
        #expect(listed(LibrarySort(.recents, reversed: true)) == ["e", "News: c", "Tech: ba", "d"])
        #expect(listed(LibrarySort(.alphabetical)) == ["News: c", "d", "e", "Tech: ab"])
    }
}
