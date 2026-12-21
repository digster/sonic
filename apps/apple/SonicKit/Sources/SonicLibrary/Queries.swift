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
