import Foundation
import SonicModel
import SwiftData

// The fetches screens make, in one place, so the tests check the very
// predicates and orders the screens use (`@Query(Episode.recent(since:))`).

extension Episode {
    /// Home's "New from your shows": episodes still in their feeds, published (or,
    /// undated, first seen) at or after `since`, newest first. There is no row
    /// limit: a cap would cut a show's group short, or hide a weekly show behind
    /// a daily one.
    public static func recent(since: Int64) -> FetchDescriptor<Episode> {
        FetchDescriptor(
            predicate: #Predicate { $0.inFeed && $0.listedAt >= since },
            sortBy: [SortDescriptor(\.listedAt, order: .reverse), SortDescriptor(\.guid)])
    }

    /// Where Home's window starts: `ShowGroups.recentDays` before `now`.
    public static func recentWindowStart(now: Instant) -> Int64 {
        now.adding(days: -ShowGroups.recentDays).millisecondsSinceEpoch
    }

    /// A show's episodes, newest first; ones gone from the feed included.
    public static func ofShow(_ showID: String) -> FetchDescriptor<Episode> {
        FetchDescriptor(
            predicate: #Predicate { $0.showID == showID },
            sortBy: [SortDescriptor(\.listedAt, order: .reverse), SortDescriptor(\.guid)])
    }

    /// One episode by its key.
    public static func withKey(showID: String, guid: String) -> FetchDescriptor<Episode> {
        var descriptor = FetchDescriptor<Episode>(predicate: #Predicate { $0.showID == showID && $0.guid == guid })
        descriptor.fetchLimit = 1
        return descriptor
    }
}

extension Show {
    /// The shows whose last check failed, and why (`refreshError`), until one works.
    public static func withFailedCheck() -> FetchDescriptor<Show> {
        FetchDescriptor(predicate: #Predicate { $0.refreshError != nil })
    }
}

extension ListeningProgress {
    /// Home's "Continue listening": started, not finished, of an episode in the
    /// library, the most recently touched first.
    public static func inProgress(limit: Int = 20) -> FetchDescriptor<ListeningProgress> {
        var descriptor = FetchDescriptor<ListeningProgress>(
            predicate: #Predicate { !$0.played && $0.positionSec > 0 && $0.episode != nil },
            sortBy: [SortDescriptor(\.changedAt, order: .reverse)])
        descriptor.fetchLimit = limit
        return descriptor
    }
}

extension Show {
    /// One show by its id.
    public static func withID(_ showID: String) -> FetchDescriptor<Show> {
        var descriptor = FetchDescriptor<Show>(predicate: #Predicate { $0.showID == showID })
        descriptor.fetchLimit = 1
        return descriptor
    }

    /// What a list calls it: its address, until its feed has given a title.
    var listedName: String { title ?? feedURL }

    /// Shows by title as people read them ("the Slow Lathe" between R and T).
    public static func byTitle(_ shows: [Show]) -> [Show] {
        shows.sorted { $0.listedName.localizedStandardCompare($1.listedName) == .orderedAscending }
    }
}

extension Download {
    /// One episode's download.
    public static func withKey(showID: String, guid: String) -> FetchDescriptor<Download> {
        var descriptor = FetchDescriptor<Download>(
            predicate: #Predicate { $0.showID == showID && $0.episodeGuid == guid })
        descriptor.fetchLimit = 1
        return descriptor
    }

    /// A show's episodes that are on this Mac.
    public static func doneOfShow(_ showID: String) -> FetchDescriptor<Download> {
        let done = DownloadState.done.rawValue
        return FetchDescriptor(predicate: #Predicate { $0.showID == showID && $0.state == done })
    }

    /// The download's episode key.
    public var ref: EpisodeRef { EpisodeRef(showID: showID, guid: episodeGuid) }

    /// Its state, as a value.
    public var downloadState: DownloadState { DownloadState(rawValue: state) ?? .failed }
}

extension ChapterSet {
    /// One episode's cached chapters.
    public static func withKey(showID: String, guid: String) -> FetchDescriptor<ChapterSet> {
        var descriptor = FetchDescriptor<ChapterSet>(
            predicate: #Predicate { $0.showID == showID && $0.episodeGuid == guid })
        descriptor.fetchLimit = 1
        return descriptor
    }

    /// The chapters, decoded.
    public var chapters: [Chapter] { ChapterCodec.decode(chaptersJSON) }
}

extension HistoryEntry {
    /// The latest `limit` stretches of listening, newest first.
    public static func latest(_ limit: Int) -> FetchDescriptor<HistoryEntry> {
        var descriptor = FetchDescriptor<HistoryEntry>(
            sortBy: [SortDescriptor(\.startedAt, order: .reverse), SortDescriptor(\.entryID)])
        descriptor.fetchLimit = limit
        return descriptor
    }

    /// The entry as the days are made from it (`ListeningDay`).
    public var stretch: ListeningStretch {
        ListeningStretch(
            episode: EpisodeRef(showID: showID, guid: episodeGuid), startedAt: startedAt, listenedSec: listenedSec,
            completed: completed == true)
    }
}

extension SavedEpisode {
    /// Saved, most recently saved first.
    public static func all() -> FetchDescriptor<SavedEpisode> {
        FetchDescriptor(sortBy: [SortDescriptor(\.savedAt, order: .reverse), SortDescriptor(\.episodeGuid)])
    }

    /// A show's saved episodes.
    public static func ofShow(_ showID: String) -> FetchDescriptor<SavedEpisode> {
        FetchDescriptor(predicate: #Predicate { $0.showID == showID })
    }

    /// One episode's saved entry, if it is saved.
    public static func withKey(_ ref: EpisodeRef) -> FetchDescriptor<SavedEpisode> {
        let (showID, guid) = (ref.showID, ref.guid)
        var descriptor = FetchDescriptor<SavedEpisode>(
            predicate: #Predicate { $0.showID == showID && $0.episodeGuid == guid })
        descriptor.fetchLimit = 1
        return descriptor
    }
}

extension Playlist {
    /// One playlist by its id.
    public static func withID(_ playlistID: String) -> FetchDescriptor<Playlist> {
        var descriptor = FetchDescriptor<Playlist>(predicate: #Predicate { $0.playlistID == playlistID })
        descriptor.fetchLimit = 1
        return descriptor
    }

    /// Playlists by name as people read them ("Mix 2" before "Mix 10").
    public static func byName(_ playlists: [Playlist]) -> [Playlist] {
        playlists.sorted {
            let order = $0.name.localizedStandardCompare($1.name)
            return order == .orderedSame ? $0.playlistID < $1.playlistID : order == .orderedAscending
        }
    }
}

extension PlaylistItem {
    /// A playlist's items, in play order.
    public static func ofPlaylist(_ playlistID: String) -> FetchDescriptor<PlaylistItem> {
        FetchDescriptor(
            predicate: #Predicate { $0.playlistID == playlistID }, sortBy: [SortDescriptor(\.position)])
    }

    /// Every playlist's item for one episode: where it already is, and the
    /// details cached with it. In one order, so every reader picks the same copy.
    public static func ofEpisode(_ ref: EpisodeRef) -> FetchDescriptor<PlaylistItem> {
        let (showID, guid) = (ref.showID, ref.guid)
        return FetchDescriptor(
            predicate: #Predicate { $0.showID == showID && $0.episodeGuid == guid },
            sortBy: [SortDescriptor(\.playlistID)])
    }
}

// MARK: - Many episodes at once

// What a list that names episodes by key needs, each kind in one query however
// long the list is. SwiftData runs every live query again after every save, so
// a query per row would run hundreds each time playback saves its place.
//
// They match on the episode key alone, which SwiftData can look up as a set. A
// key is unique only within a show, so rows of another show can come along:
// `EpisodeIndex` files each under its whole key.

extension Episode {
    public static func withGuids(_ guids: [String]) -> FetchDescriptor<Episode> {
        FetchDescriptor(predicate: #Predicate { guids.contains($0.guid) })
    }
}

extension ListeningProgress {
    public static func withGuids(_ guids: [String]) -> FetchDescriptor<ListeningProgress> {
        FetchDescriptor(predicate: #Predicate { guids.contains($0.episodeGuid) })
    }
}

extension SavedEpisode {
    public static func withGuids(_ guids: [String]) -> FetchDescriptor<SavedEpisode> {
        FetchDescriptor(predicate: #Predicate { guids.contains($0.episodeGuid) })
    }
}

extension PlaylistItem {
    /// In the order of `ofEpisode`, so a list and the player pick the same copy.
    public static func withGuids(_ guids: [String]) -> FetchDescriptor<PlaylistItem> {
        FetchDescriptor(
            predicate: #Predicate { guids.contains($0.episodeGuid) }, sortBy: [SortDescriptor(\.playlistID)])
    }
}
