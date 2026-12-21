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

extension ListeningProgress {
    /// One episode's progress, whether or not its show is followed.
    public static func withKey(_ ref: EpisodeRef) -> FetchDescriptor<ListeningProgress> {
        let (showID, guid) = (ref.showID, ref.guid)
        var descriptor = FetchDescriptor<ListeningProgress>(
            predicate: #Predicate { $0.showID == showID && $0.episodeGuid == guid })
        descriptor.fetchLimit = 1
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
}

extension Download {
    /// One episode's download.
    public static func withKey(showID: String, guid: String) -> FetchDescriptor<Download> {
        var descriptor = FetchDescriptor<Download>(
            predicate: #Predicate { $0.showID == showID && $0.episodeGuid == guid })
        descriptor.fetchLimit = 1
        return descriptor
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

extension SavedEpisode {
    /// Saved, most recently saved first.
    public static func all() -> FetchDescriptor<SavedEpisode> {
        FetchDescriptor(sortBy: [SortDescriptor(\.savedAt, order: .reverse), SortDescriptor(\.episodeGuid)])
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
