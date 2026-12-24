import Foundation
import SonicLibrary
import SonicModel

/// The playlist name sheet's job: a new playlist (holding `episodes`, when it
/// was asked for from an episode's menu), or another name for one.
enum PlaylistNameRequest: Identifiable, Equatable {
    case create(adding: [EpisodeRef])
    case rename(id: String, name: String)

    var id: String {
        switch self {
        case .create: "create"
        case .rename(let id, _): id
        }
    }
}

/// A playlist the person asked to delete, waiting for them to confirm.
struct PendingPlaylistDeletion: Equatable {
    let id: String
    let name: String
}

extension Notice {
    /// What a playlist file came to; nil when one playlist was added, which the
    /// window opens instead.
    static func importedPlaylists(_ result: PlaylistImportResult) -> Notice? {
        switch result {
        case .imported(let added, let unchanged):
            if added.count == 1, unchanged == 0 { return nil }
            let known =
                switch unchanged {
                case 0: ""
                case 1: "1 playlist was already up to date."
                default: "\(unchanged) playlists were already up to date."
                }
            guard !added.isEmpty else {
                return Notice(
                    title: "No new playlists", message: known.isEmpty ? "The file has no playlists in it." : known)
            }
            let names = added.map { "• \($0.name): \(PlaylistText.count($0.episodeCount))" }
            return Notice(
                title: added.count == 1 ? "Imported 1 playlist" : "Imported \(added.count) playlists",
                message: (names + [known].filter { !$0.isEmpty }).joined(separator: "\n"))
        case .rejected:
            return Notice(
                title: "The file could not be imported", message: "It isn't a playlist file Sonic can read.")
        case .newer:
            return Notice(
                title: "The file could not be imported",
                message: "It is from a newer version of Sonic. Update Sonic to import it.")
        }
    }
}

/// Manual playlists: what the sidebar, the playlist page and the menus ask for.
extension AppModel {
    /// Opens the name sheet for a new playlist, to hold `episodes` if any.
    func askForNewPlaylist(adding episodes: [EpisodeRef] = []) {
        playlistNameRequest = .create(adding: episodes)
    }

    func askToRename(_ playlist: Playlist) {
        playlistNameRequest = .rename(id: playlist.playlistID, name: playlist.name)
    }

    func askToDelete(_ playlist: Playlist) {
        pendingPlaylistDeletion = PendingPlaylistDeletion(id: playlist.playlistID, name: playlist.name)
    }

    /// Does what the name sheet was opened for. A new empty playlist opens, to
    /// be filled; one made for an episode leaves the window where it is.
    func confirmName(_ name: String, for request: PlaylistNameRequest) async {
        do {
            switch request {
            case .create(let episodes):
                let id = try await library.createPlaylist(named: name, adding: episodes)
                if episodes.isEmpty { selection = .playlist(id) }
            case .rename(let id, _):
                try await library.renamePlaylist(id, to: name)
            }
        } catch {
            SonicLog.playlists.error("could not name a playlist: \(String(describing: error), privacy: .public)")
            notice = Notice(title: "The playlist could not be saved", message: error.localizedDescription)
        }
    }

    /// Deletes a playlist, and leaves its page if it is open.
    func deletePlaylist(_ id: String) async {
        pendingPlaylistDeletion = nil
        do {
            try await library.deletePlaylist(id)
        } catch {
            SonicLog.playlists.error("could not delete \(id, privacy: .public): \(error)")
            notice = Notice(title: "The playlist could not be deleted", message: error.localizedDescription)
            return
        }
        if selection == .playlist(id) { selection = .place(.home) }
    }

    func addToPlaylist(_ id: String, _ refs: [EpisodeRef]) {
        listen("could not add to playlist \(id)") { try await $0.addToPlaylist(id, refs) }
    }

    func removeFromPlaylist(_ id: String, _ refs: [EpisodeRef]) {
        listen("could not take episodes out of playlist \(id)") { try await $0.removeFromPlaylist(id, refs) }
    }

    /// Keeps every episode of a playlist in Saved.
    func savePlaylistEpisodes(_ id: String) {
        let spotifySaves = spotifySaves
        listen("could not save the episodes of playlist \(id)") {
            try await $0.savePlaylistEpisodes(id)
            await spotifySaves.send()
        }
    }

    /// Puts a playlist in `order`, its whole list after a drag.
    func reorderPlaylist(_ id: String, as order: [EpisodeRef]) {
        listen("could not reorder playlist \(id)") { try await $0.reorderPlaylist(id, as: order) }
    }

    /// Plays a playlist through, from its first episode that can play or from
    /// `start`: the rest go to the front of Up Next, ahead of what was queued.
    func playPlaylist(_ id: String, from start: EpisodeRef? = nil) {
        Task {
            let episodes = await library.playableEpisodes(ofPlaylist: id, from: start)
            guard let first = episodes.first, start == nil || first == start else {
                notice = Notice(
                    title: "Nothing to play",
                    message: start == nil
                        ? "This playlist has no episode Sonic knows the audio of."
                        : "Follow the show to play this episode. Its feed has the audio.")
                return
            }
            await player.play(through: episodes)
        }
    }

    /// Imports a playlist file the person picked. One new playlist opens;
    /// otherwise an alert says what happened.
    func importPlaylists(from url: URL) async {
        do {
            let result = try await library.importPlaylists(try read(url))
            notice = .importedPlaylists(result)
            if case .imported(let added, _) = result, added.count == 1 { selection = .playlist(added[0].id) }
        } catch {
            SonicLog.playlists.error("could not import \(url.lastPathComponent, privacy: .public): \(error)")
            notice = Notice(title: "The file could not be imported", message: error.localizedDescription)
        }
    }
}

/// Words for a playlist, shared by the sidebar, its page and the alerts.
enum PlaylistText {
    static func count(_ episodes: Int) -> String {
        episodes == 1 ? "1 episode" : "\(episodes) episodes"
    }

    /// The playlist page's button that saves: what it would save, all of the
    /// playlist or the `selected` rows, and whether there is anything left to.
    static func save(selected: Int, unsaved: Int) -> String {
        switch (selected, unsaved) {
        case (0, 0): "All Saved"
        case (0, _): "Save All"
        case (1, 0): "Selection Saved"
        case (_, 0): "\(selected) Saved"
        case (1, _): "Save Selected"
        default: "Save \(selected) Selected"
        }
    }

    /// "spotify" → "Spotify": the contract's source tags are lowercase words
    /// joined by hyphens.
    static func source(_ tag: String) -> String {
        tag.split(separator: "-").map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
    }

    /// "12 episodes · Imported from Spotify".
    static func summary(count: Int, source tag: String?) -> String {
        [Self.count(count), tag.map { "Imported from \(source($0))" }].compactMap(\.self).joined(separator: " · ")
    }
}
