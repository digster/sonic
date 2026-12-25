import SonicModel
import SwiftData

/// When the shows and the playlists were last heard, by id: when an episode of theirs was
/// last begun, in milliseconds since 1970. It is what sorting by recents goes by
/// (`LibrarySort`), on every device alike, since it comes from the synced history.
public struct LastHeard: Sendable, Equatable {
    public private(set) var shows: [String: Int64] = [:]
    public private(set) var playlists: [String: Int64] = [:]

    public init() {}

    /// Notes that `showID` was heard at `time`, unless it was later.
    mutating func note(show showID: String, at time: Int64) {
        shows[showID] = max(shows[showID] ?? time, time)
    }

    mutating func note(playlist playlistID: String, at time: Int64) {
        playlists[playlistID] = max(playlists[playlistID] ?? time, time)
    }
}

extension Library {
    /// When everything was last heard. `started` is the episode that began to play last,
    /// which the history has only once it stops.
    ///
    /// It goes through the whole history, on a context of its own and off the main thread:
    /// ask again when `onHeardChange` says so, not with every save.
    @concurrent
    public func lastHeard(with started: ListeningStretch? = nil) async -> LastHeard {
        var heard = LastHeard()
        do {
            let context = ModelContext(store.modelContainer)
            var history = FetchDescriptor<HistoryEntry>()
            history.propertiesToFetch = [\.showID, \.episodeGuid, \.startedAt]
            var episodes: [EpisodeRef: Int64] = [:]
            func note(_ ref: EpisodeRef, at time: Int64) {
                heard.note(show: ref.showID, at: time)
                episodes[ref] = max(episodes[ref] ?? time, time)
            }
            for entry in try context.fetch(history) {
                note(EpisodeRef(showID: entry.showID, guid: entry.episodeGuid), at: entry.startedAt)
            }
            if let started { note(started.episode, at: started.startedAt) }

            var items = FetchDescriptor<PlaylistItem>()
            items.propertiesToFetch = [\.playlistID, \.showID, \.episodeGuid]
            for item in try context.fetch(items) {
                guard let time = episodes[item.ref] else { continue }
                heard.note(playlist: item.playlistID, at: time)
            }
        } catch {
            SonicLog.db.error("could not read what was heard: \(String(describing: error), privacy: .public)")
        }
        return heard
    }

    /// Calls `listener`, from any thread, after each save that can change `lastHeard`: a stretch
    /// of listening, here or from Drive, and a playlist's episodes. There is one listener.
    public func onHeardChange(_ listener: @escaping @Sendable () -> Void) {
        store.heardChanges.listen(listener)
    }
}

// MARK: - The lists

extension LibrarySort {
    /// Shows in this order.
    public func shows(_ shows: [Show], _ heard: LastHeard) -> [Show] {
        sorted(shows) {
            Key(id: $0.showID, name: $0.listedName, addedAt: $0.subscribedAt, usedAt: heard.shows[$0.showID])
        }
    }

    /// Playlists in this order. Changing one is using it too.
    public func playlists(_ playlists: [Playlist], _ heard: LastHeard) -> [Playlist] {
        sorted(playlists) {
            Key(
                id: $0.playlistID, name: $0.name, addedAt: $0.createdAt,
                usedAt: max($0.changedAt, heard.playlists[$0.playlistID] ?? $0.changedAt))
        }
    }

    /// The folders, then the shows that are in none, all in this order, as are the shows in
    /// each folder. A folder has no dates of its own: its shows' latest count.
    public func shelved(_ shows: [Show], _ heard: LastHeard) -> ShelvedShows {
        let shelved = ShelvedShows(self.shows(shows, heard))
        let folders = sorted(shelved.folders) { folder in
            Key(
                id: folder.name, name: folder.name, addedAt: folder.shows.map(\.subscribedAt).max(),
                usedAt: folder.shows.compactMap { heard.shows[$0.showID] }.max())
        }
        return ShelvedShows(folders: folders, loose: shelved.loose)
    }
}
