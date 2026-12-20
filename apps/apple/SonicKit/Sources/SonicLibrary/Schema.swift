import Foundation
import SwiftData

// The Mac's local database, in SwiftData. It holds the same records as the
// phone's Room database (apps/android/core/data/.../db/Entities.kt), so Drive
// sync can map one onto the other field by field:
//
// - Times are whole milliseconds since 1970 (UTC) in `Int64`, the precision of
//   every synced time (schema/README.md, "Timestamps"). `Date` is a `Double` of
//   seconds since 2001 and cannot promise exact milliseconds; `Instant` reads them.
// - Records that sync through Drive carry `changedAt` (newest wins on merge) and
//   `extrasJSON`, the canonical JSON of fields this version does not know, so an
//   older app never strips what a newer one wrote. Removing such a record leaves
//   a `Removal` marker.
// - Keys are strings compared exactly, as the contract's are: the show id and
//   the feed item's key (`guid`, the contract's episodeGuid).
//
// The schema is versioned from its first release, so every later change is an
// explicit stage of `LibraryMigrationPlan` rather than a guess SwiftData makes.

/// Version 1 of the library's schema.
public enum LibrarySchemaV1: VersionedSchema {
    public static var versionIdentifier: Schema.Version { Schema.Version(1, 0, 0) }

    public static var models: [any PersistentModel.Type] {
        [Show.self, Episode.self, ListeningProgress.self, Removal.self]
    }

    /// A followed show: a record of subscriptions.json, plus this Mac's refresh state.
    ///
    /// Only following, unfollowing, a feed moving and the show's own choices are
    /// changes (`changedAt`). Title, artwork and the rest are caches each device
    /// fills from the feed; stamping them on every refresh would make two devices
    /// overwrite each other through Drive forever.
    @Model
    public final class Show {
        #Unique<Show>([\.showID])

        /// The contract's show id (`PodcastID`): podcast:guid, or UUIDv5 of the feed URL.
        public var showID: String
        public var feedURL: String
        public var title: String?
        public var author: String?
        /// The feed's channel description.
        public var summary: String?
        public var imageURL: String?
        public var link: String?
        public var language: String?
        public var explicit: Bool?
        /// `episodic` or `serial`.
        public var showType: String?

        // Synced choices; nil means "as Settings say".
        public var folder: String?
        public var itunesID: Int64?
        public var podcastIndexID: Int64?
        public var spotifyID: String?
        public var playbackSpeed: Double?
        public var skipIntroSec: Int64?
        public var skipOutroSec: Int64?
        /// `off`, `latest` or `all`.
        public var autoDownload: String?
        public var notifyNewEpisodes: Bool?

        public var subscribedAt: Int64
        /// When the synced part of this record last changed: newest wins on merge.
        public var changedAt: Int64
        public var extrasJSON: String?

        // Local only: conditional requests and the outcome of the last refresh.
        public var etag: String?
        public var lastModified: String?
        public var lastRefreshAt: Int64?
        /// Why the last refresh failed; nil when it worked.
        public var refreshError: String?

        /// The show's episodes. Unfollowing deletes them; progress stays (it is the owner's).
        @Relationship(deleteRule: .cascade, inverse: \Episode.show)
        public var episodes: [Episode] = []

        public init(showID: String, feedURL: String, subscribedAt: Int64, changedAt: Int64) {
            self.showID = showID
            self.feedURL = feedURL
            self.subscribedAt = subscribedAt
            self.changedAt = changedAt
        }
    }

    /// An episode as last read from its feed. A local cache: it does not sync.
    @Model
    public final class Episode {
        #Unique<Episode>([\.showID, \.guid])
        #Index<Episode>([\.listedAt], [\.showID])

        public var showID: String
        /// The contract's episodeGuid: the feed item's key.
        public var guid: String
        public var title: String?
        public var publishedAt: Int64?
        public var enclosureURL: String?
        public var enclosureType: String?
        public var enclosureLength: Int64?
        public var durationSec: Int64?
        public var seasonNumber: Int64?
        public var episodeNumber: Int64?
        /// `full`, `trailer` or `bonus`.
        public var episodeType: String?
        public var explicit: Bool?
        public var link: String?
        public var imageURL: String?
        /// The item's description: show notes, usually HTML.
        public var showNotes: String?
        public var chaptersURL: String?
        /// When this Mac first saw the episode: what "new" is measured by.
        public var firstSeenAt: Int64
        /// The publication date, or the first-seen time for an undated episode.
        /// Stored rather than computed so Home can filter and sort on it in the database.
        public var listedAt: Int64
        /// False once the episode has dropped out of its feed (it stays for progress).
        public var inFeed: Bool

        public var show: Show?

        /// This episode's progress, when there is any. Deleting the episode leaves
        /// the progress in place (unlinked); following the show again links it back.
        @Relationship(deleteRule: .nullify, inverse: \ListeningProgress.episode)
        public var progress: ListeningProgress?

        public init(showID: String, guid: String, firstSeenAt: Int64, publishedAt: Int64?) {
            self.showID = showID
            self.guid = guid
            self.firstSeenAt = firstSeenAt
            self.publishedAt = publishedAt
            self.listedAt = publishedAt ?? firstSeenAt
            self.inFeed = true
        }
    }

    /// Played state and resume position: a record of progress.json.
    ///
    /// Keyed by show id and episode key, not by the episode row, because progress
    /// outlives the episode (unfollowing) and can arrive through Drive before the
    /// show is followed here. `episode` links it to the row when there is one.
    @Model
    public final class ListeningProgress {
        #Unique<ListeningProgress>([\.showID, \.episodeGuid])
        #Index<ListeningProgress>([\.changedAt])

        public var showID: String
        public var episodeGuid: String
        public var positionSec: Int64
        public var durationSec: Int64?
        public var played: Bool
        public var changedAt: Int64
        public var extrasJSON: String?

        public var episode: Episode?

        public init(showID: String, episodeGuid: String, positionSec: Int64, played: Bool, changedAt: Int64) {
            self.showID = showID
            self.episodeGuid = episodeGuid
            self.positionSec = positionSec
            self.played = played
            self.changedAt = changedAt
        }
    }

    /// A removal marker for any keyed Drive file (schema/README.md, "Merging").
    /// `kind` names the file (`subscriptions`, `saved`, `progress`, `playlists`);
    /// `key1` and `key2` are the record's key fields (`key2` is empty for files
    /// keyed by one field).
    @Model
    public final class Removal {
        #Unique<Removal>([\.kind, \.key1, \.key2])

        public var kind: String
        public var key1: String
        public var key2: String
        public var removedAt: Int64
        public var extrasJSON: String?

        public init(kind: String, key1: String, key2: String = "", removedAt: Int64) {
            self.kind = kind
            self.key1 = key1
            self.key2 = key2
            self.removedAt = removedAt
        }
    }
}

/// The current schema's models, by their plain names.
public typealias Show = LibrarySchemaV1.Show
public typealias Episode = LibrarySchemaV1.Episode
public typealias ListeningProgress = LibrarySchemaV1.ListeningProgress
public typealias Removal = LibrarySchemaV1.Removal

/// How the library's store moves between schema versions. One version so far;
/// each new version adds itself to `schemas` and a stage to `stages`.
public enum LibraryMigrationPlan: SchemaMigrationPlan {
    public static var schemas: [any VersionedSchema.Type] { [LibrarySchemaV1.self] }
    public static var stages: [MigrationStage] { [] }
}

/// Where the library lives.
public enum LibraryStoreLocation: Sendable {
    /// On disk, in the app's Application Support folder (inside its sandbox container).
    case onDisk
    /// In memory only: for tests and previews.
    case inMemory
}

extension ModelContainer {
    /// The library's container: the current schema, its migration plan, and a
    /// store named `Sonic` (Sonic.store), not SwiftData's generic default.store.
    public static func library(_ location: LibraryStoreLocation = .onDisk) throws -> ModelContainer {
        let schema = Schema(versionedSchema: LibrarySchemaV1.self)
        let configuration = ModelConfiguration(
            "Sonic", schema: schema, isStoredInMemoryOnly: location == .inMemory, allowsSave: true)
        return try ModelContainer(
            for: schema, migrationPlan: LibraryMigrationPlan.self, configurations: [configuration])
    }
}
