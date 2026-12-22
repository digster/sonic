import Foundation
import SonicLibrary
import SonicModel
import SonicPlayback
import SwiftData
import Testing

@testable import Sonic

/// A network with nothing on it: playlists need none.
private struct NoTransport: FeedTransport {
    func fetch(_ url: String, etag: String?, lastModified: String?) async throws(FeedFetchError) -> FetchResult {
        throw FeedFetchError("the server answered 404")
    }
}

/// What the window does around playlists; the rules themselves are SonicKit's
/// (`PlaylistTests`).
@MainActor
@Suite("Playlists in the app")
struct PlaylistModelTests {
    let model: AppModel
    let episode = EpisodeRef(showID: "9b024349-ccf0-5f69-a609-6b82873eab3c", guid: "news-1")

    init() throws {
        let container = try ModelContainer.library(.inMemory)
        let library = Library(container: container, transport: NoTransport())
        let defaults = try #require(UserDefaults(suiteName: "sonic-app-tests-\(UUID().uuidString)"))
        model = AppModel(
            container: container, library: library, refresher: Refresher(library: library, defaults: defaults),
            search: .offline(), player: .forTests(library, defaults: defaults),
            downloads: Downloader(
                library: library, folder: try AppModel.temporaryDownloads(),
                settings: DownloadSettings(defaults: defaults)),
            sync: .offline(library), isTestHost: true)
    }

    private func playlists() throws -> [Playlist] {
        Playlist.byName(try ModelContext(model.container).fetch(FetchDescriptor<Playlist>()))
    }

    /// A file of playlists with one episode each.
    private func file(_ playlists: [(id: String, name: String)], schemaVersion: Int = 1) throws -> URL {
        let records = playlists.map {
            """
            {"id": "\($0.id)", "name": "\($0.name)", "changedAt": "2026-12-16T07:00:00.000Z", "source": "spotify",
             "items": [{"podcastId": "\(episode.showID)", "episodeGuid": "\(episode.guid)"}]}
            """
        }
        let text = """
            {"schemaVersion": \(schemaVersion), "updatedAt": "2026-12-18T18:03:00.000Z", "generatedBy": "sonic-tools/0.1.0",
             "playlists": [\(records.joined(separator: ","))], "removed": []}
            """
        let url = FileManager.default.temporaryDirectory.appending(path: "playlists-\(UUID().uuidString).json")
        try Data(text.utf8).write(to: url)
        return url
    }

    @Test("a new playlist opens; one made for an episode holds it and leaves the window where it is")
    func create() async throws {
        model.askForNewPlaylist()
        #expect(model.playlistNameRequest == .create(adding: []))
        await model.confirmName(" Commute ", for: .create(adding: []))
        let commute = try #require(try playlists().first)
        #expect(commute.name == "Commute")
        #expect(model.selection == .playlist(commute.playlistID))

        model.selection = .place(.home)
        await model.confirmName("Later", for: .create(adding: [episode]))
        #expect(model.selection == .place(.home))
        let later = try #require(try playlists().last)
        let items = try ModelContext(model.container).fetch(PlaylistItem.ofPlaylist(later.playlistID))
        #expect(items.map(\.ref) == [episode])
        #expect(model.notice == nil)
    }

    @Test("the page's save button says what it would save")
    func saveButton() {
        #expect(PlaylistText.save(selected: 0, unsaved: 12) == "Save All")
        #expect(PlaylistText.save(selected: 0, unsaved: 0) == "All Saved")
        #expect(PlaylistText.save(selected: 3, unsaved: 2) == "Save 3 Selected")
        #expect(PlaylistText.save(selected: 3, unsaved: 0) == "3 Saved")
        #expect(PlaylistText.save(selected: 1, unsaved: 1) == "Save Selected")
        #expect(PlaylistText.save(selected: 1, unsaved: 0) == "Selection Saved")
    }

    @Test("an episode's page opens above its playlist, and Back returns there")
    func openFromPlaylist() async throws {
        await model.confirmName("Commute", for: .create(adding: []))
        let playlist = try #require(try playlists().first)
        model.openEpisodePage(episode)
        #expect(model.selection == .playlist(playlist.playlistID))
        #expect(model.path == [.episode(showID: episode.showID, guid: episode.guid)])
    }

    @Test("renaming keeps the page open; a refused name says why")
    func rename() async throws {
        await model.confirmName("Commute", for: .create(adding: []))
        let playlist = try #require(try playlists().first)
        model.askToRename(playlist)
        #expect(model.playlistNameRequest == .rename(id: playlist.playlistID, name: "Commute"))
        await model.confirmName("Morning", for: .rename(id: playlist.playlistID, name: "Commute"))
        #expect(try playlists().map(\.name) == ["Morning"])
        #expect(model.selection == .playlist(playlist.playlistID))

        await model.confirmName("  ", for: .rename(id: playlist.playlistID, name: "Morning"))
        #expect(model.notice?.message == "A playlist's name has 1 to 200 characters.")
        #expect(try playlists().map(\.name) == ["Morning"])
    }

    @Test("deleting asks first; deleting the open playlist goes Home, another leaves the window alone")
    func delete() async throws {
        await model.confirmName("A", for: .create(adding: []))
        await model.confirmName("B", for: .create(adding: []))
        let (a, b) = (try playlists()[0], try playlists()[1])
        #expect(model.selection == .playlist(b.playlistID))

        model.askToDelete(a)
        #expect(model.pendingPlaylistDeletion == PendingPlaylistDeletion(id: a.playlistID, name: "A"))
        #expect(model.isPlaylistDeletionShown)
        await model.deletePlaylist(a.playlistID)
        #expect(!model.isPlaylistDeletionShown)
        #expect(model.selection == .playlist(b.playlistID))

        await model.deletePlaylist(b.playlistID)
        #expect(model.selection == .place(.home))
        #expect(try playlists().isEmpty)
    }

    @Test("importing one playlist opens it; importing it again, or several, says what happened")
    func importFiles() async throws {
        let (one, two) = ("6f1c2d3e-4a5b-4c6d-8e7f-901a2b3c4d5e", "a0b1c2d3-e4f5-4a6b-8c7d-e8f9a0b1c2d3")
        let single = try file([(one, "Commute")])
        let both = try file([(one, "Commute"), (two, "Later")])
        defer { for url in [single, both] { try? FileManager.default.removeItem(at: url) } }

        model.chooseFile(for: .playlist)
        #expect(model.isFilePickerShown)
        await model.importFile(from: single)
        #expect(model.notice == nil)
        #expect(model.selection == .playlist(one))

        await model.importFile(from: single)
        #expect(
            model.notice == Notice(title: "No new playlists", message: "1 playlist was already up to date."))
        await model.importFile(from: both)
        #expect(
            model.notice
                == Notice(
                    title: "Imported 1 playlist",
                    message: "• Later: 1 episode\n1 playlist was already up to date."))
        #expect(model.selection == .playlist(two))
    }

    @Test("a file that is not playlists, is newer, or is gone says why and changes nothing")
    func importRefused() async throws {
        let bad = FileManager.default.temporaryDirectory.appending(path: "bad-\(UUID().uuidString).json")
        try Data("{}".utf8).write(to: bad)
        let newer = try file([], schemaVersion: 2)
        defer { for url in [bad, newer] { try? FileManager.default.removeItem(at: url) } }

        await model.importPlaylists(from: bad)
        #expect(model.notice?.message == "It isn't a playlist file Sonic can read.")
        await model.importPlaylists(from: newer)
        #expect(model.notice?.message == "It is from a newer version of Sonic. Update Sonic to import it.")
        model.notice = nil
        await model.importPlaylists(from: URL(filePath: "/nowhere/playlist.json"))
        #expect(model.notice?.title == "The file could not be imported")
        #expect(try playlists().isEmpty)
        #expect(model.selection == .place(.home))
    }

    @Test("playing a playlist with nothing to play says so and leaves the player alone")
    func playNothing() async throws {
        await model.confirmName("Later", for: .create(adding: [episode]))
        let id = try #require(try playlists().first).playlistID
        for (start, message) in [
            (nil, "This playlist has no episode Sonic knows the audio of."),
            (episode, "Follow the show to play this episode. Its feed has the audio."),
        ] as [(EpisodeRef?, String)] {
            model.notice = nil
            model.playPlaylist(id, from: start)
            for _ in 0..<100 where model.notice == nil { try await Task.sleep(for: .milliseconds(20)) }
            #expect(model.notice == Notice(title: "Nothing to play", message: message))
        }
        #expect(model.player.episode == nil)
        #expect(await model.library.upNext().isEmpty)
    }

    @Test("a playlist's size and origin read as people say them")
    func texts() {
        #expect(PlaylistText.summary(count: 1, source: nil) == "1 episode")
        #expect(PlaylistText.summary(count: 12, source: "spotify") == "12 episodes · Imported from Spotify")
        #expect(PlaylistText.source("pocket-casts") == "Pocket Casts")
    }
}
