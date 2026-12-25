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
    /// `kind` names the file (`subscriptions`, `saved`, `progress`, `playlists`, `bookmarks`);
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

/// Version 2: what playback needs. Listening history (a record of
/// `history-<year>.json`), Up Next, downloads and chapters join version 1's
/// models, which are unchanged.
///
/// The new models are keyed by strings (show id and episode key), like
/// progress, and hold no relationship to `Episode`: their rows outlive the
/// episode (history is the owner's; a queued or downloaded episode can be
/// unfollowed), and a relationship would change `Episode`'s own definition.
/// Screens find the episode by its key (`Episode.withKey`).
public enum LibrarySchemaV2: VersionedSchema {
    public static var versionIdentifier: Schema.Version { Schema.Version(2, 0, 0) }

    public static var models: [any PersistentModel.Type] {
        [
            LibrarySchemaV1.Show.self, LibrarySchemaV1.Episode.self, LibrarySchemaV1.ListeningProgress.self,
            LibrarySchemaV1.Removal.self, HistoryEntry.self, QueueEntry.self, Download.self, ChapterSet.self,
        ]
    }

    /// One stretch of listening: a record of history-<year>.json. Entries only
    /// accumulate; they are never changed or removed, so they merge without conflicts.
    @Model
    public final class HistoryEntry {
        #Unique<HistoryEntry>([\.entryID])
        #Index<HistoryEntry>([\.startedAt])

        /// A random UUID: the record's key in the contract (`id`).
        public var entryID: String
        public var showID: String
        public var episodeGuid: String
        /// When the stretch began (wall clock).
        public var startedAt: Int64
        /// Real seconds listened, whatever the speed.
        public var listenedSec: Int64
        /// True when the stretch ran to the episode's end.
        public var completed: Bool?
        /// Which app recorded it: `mac` here.
        public var device: String?
        public var extrasJSON: String?

        public init(
            entryID: String, showID: String, episodeGuid: String, startedAt: Int64, listenedSec: Int64,
            completed: Bool?, device: String?
        ) {
            self.entryID = entryID
            self.showID = showID
            self.episodeGuid = episodeGuid
            self.startedAt = startedAt
            self.listenedSec = listenedSec
            self.completed = completed
            self.device = device
        }
    }

    /// An episode in Up Next. Local to this Mac (decision D8: the queue changes
    /// too often to merge well). Positions are dense from 0, and an episode is in
    /// the queue at most once: every change rewrites them in one save.
    @Model
    public final class QueueEntry {
        #Unique<QueueEntry>([\.showID, \.episodeGuid])
        #Index<QueueEntry>([\.position])

        public var showID: String
        public var episodeGuid: String
        public var position: Int

        public init(showID: String, episodeGuid: String, position: Int) {
            self.showID = showID
            self.episodeGuid = episodeGuid
            self.position = position
        }
    }

    /// An episode's audio kept on this Mac, or on its way. Local only: each
    /// device chooses what to keep offline. The file is named in the downloads
    /// folder (`fileName`), so the record survives the folder moving.
    @Model
    public final class Download {
        #Unique<Download>([\.showID, \.episodeGuid])
        #Index<Download>([\.requestedAt])

        public var showID: String
        public var episodeGuid: String
        /// The audio address it is fetched from.
        public var url: String
        public var fileName: String
        /// A `DownloadState` raw value.
        public var state: String
        public var bytesDone: Int64
        /// Nil until the server says how big the file is.
        public var bytesTotal: Int64?
        public var requestedAt: Int64
        public var finishedAt: Int64?
        /// True when automatic downloads fetched it rather than a click.
        public var automatic: Bool
        /// Why it failed, written to be shown.
        public var error: String?

        public init(
            showID: String, episodeGuid: String, url: String, fileName: String, state: String, requestedAt: Int64,
            automatic: Bool
        ) {
            self.showID = showID
            self.episodeGuid = episodeGuid
            self.url = url
            self.fileName = fileName
            self.state = state
            self.bytesDone = 0
            self.requestedAt = requestedAt
            self.automatic = automatic
        }
    }

    /// An episode's chapters as last found: a cache, not synced. One row per
    /// episode, so an episode without chapters is remembered as such and not
    /// looked up every time it plays.
    @Model
    public final class ChapterSet {
        #Unique<ChapterSet>([\.showID, \.episodeGuid])

        public var showID: String
        public var episodeGuid: String
        /// A `ChapterSource` raw value: where they came from.
        public var source: String
        /// Sonic's own compact JSON of the list (`ChapterCodec`).
        public var chaptersJSON: String
        public var fetchedAt: Int64

        public init(showID: String, episodeGuid: String, source: String, chaptersJSON: String, fetchedAt: Int64) {
            self.showID = showID
            self.episodeGuid = episodeGuid
            self.source = source
            self.chaptersJSON = chaptersJSON
            self.fetchedAt = fetchedAt
        }
    }
}

/// Version 3: saved episodes (records of `saved.json`) and manual playlists
/// (records of `playlists.json`). Earlier versions' models are unchanged.
///
/// Both name episodes by key, as version 2's models do, and keep a copy of the
/// episode's details (`EpisodeCache`): a playlist brought over from another app
/// holds episodes of shows that are not followed here, and a saved one outlives
/// unfollowing its show.
public enum LibrarySchemaV3: VersionedSchema {
    public static var versionIdentifier: Schema.Version { Schema.Version(3, 0, 0) }

    public static var models: [any PersistentModel.Type] {
        LibrarySchemaV2.models + [SavedEpisode.self, Playlist.self, PlaylistItem.self]
    }

    /// A saved episode: a bookmark to come back to, and a record of saved.json.
    @Model
    public final class SavedEpisode {
        #Unique<SavedEpisode>([\.showID, \.episodeGuid])
        #Index<SavedEpisode>([\.savedAt])

        public var showID: String
        public var episodeGuid: String
        /// When it was saved: the list's order. The contract lets it be absent.
        public var savedAt: Int64?
        public var changedAt: Int64

        // The contract's episodeCache: never authoritative, the feed's copy wins.
        public var title: String?
        public var showTitle: String?
        public var feedURL: String?
        public var enclosureURL: String?
        public var publishedAt: Int64?
        public var durationSec: Int64?

        public var extrasJSON: String?

        public init(showID: String, episodeGuid: String, savedAt: Int64?, changedAt: Int64) {
            self.showID = showID
            self.episodeGuid = episodeGuid
            self.savedAt = savedAt
            self.changedAt = changedAt
        }
    }

    /// A manual playlist: with its items, one record of playlists.json. Every
    /// change, to its name or its items, stamps `changedAt`.
    @Model
    public final class Playlist {
        #Unique<Playlist>([\.playlistID])

        /// A random UUID: the record's key in the contract (`id`).
        public var playlistID: String
        public var name: String
        public var createdAt: Int64?
        public var changedAt: Int64
        /// Where an imported playlist came from (`spotify`); nil for one made in Sonic.
        public var source: String?
        public var extrasJSON: String?

        public init(playlistID: String, name: String, createdAt: Int64?, changedAt: Int64) {
            self.playlistID = playlistID
            self.name = name
            self.createdAt = createdAt
            self.changedAt = changedAt
        }
    }

    /// An episode in a playlist. Positions are dense from 0, and an episode is
    /// in a playlist at most once. Keyed by the playlist's id rather than linked
    /// to it, so a list reads its items with one sorted query.
    @Model
    public final class PlaylistItem {
        #Unique<PlaylistItem>([\.playlistID, \.showID, \.episodeGuid])
        #Index<PlaylistItem>([\.playlistID, \.position], [\.showID, \.episodeGuid])

        public var playlistID: String
        /// Play order, from 0.
        public var position: Int
        public var showID: String
        public var episodeGuid: String

        // The contract's episodeCache: never authoritative, the feed's copy wins.
        public var title: String?
        public var showTitle: String?
        public var feedURL: String?
        public var enclosureURL: String?
        public var publishedAt: Int64?
        public var durationSec: Int64?

        public var extrasJSON: String?

        public init(playlistID: String, position: Int, showID: String, episodeGuid: String) {
            self.playlistID = playlistID
            self.position = position
            self.showID = showID
            self.episodeGuid = episodeGuid
        }
    }
}

/// Version 4: bookmarks (records of `bookmarks.json`). Earlier versions' models
/// are unchanged.
public enum LibrarySchemaV4: VersionedSchema {
    public static var versionIdentifier: Schema.Version { Schema.Version(4, 0, 0) }

    public static var models: [any PersistentModel.Type] { LibrarySchemaV3.models + [Bookmark.self] }

    /// A moment in an episode, with a note if one was written. It names the
    /// episode by key and keeps a copy of its details, as a saved episode does.
    @Model
    public final class Bookmark {
        #Unique<Bookmark>([\.bookmarkID])
        #Index<Bookmark>([\.showID, \.episodeGuid])

        /// A random UUID: the record's key in the contract (`id`).
        public var bookmarkID: String
        public var showID: String
        public var episodeGuid: String
        public var positionSec: Int64
        /// Never empty: nil when there is none.
        public var note: String?
        public var createdAt: Int64?
        public var changedAt: Int64

        // The contract's episodeCache: never authoritative, the feed's copy wins.
        public var title: String?
        public var showTitle: String?
        public var feedURL: String?
        public var enclosureURL: String?
        public var publishedAt: Int64?
        public var durationSec: Int64?

        public var extrasJSON: String?

        public init(
            bookmarkID: String, showID: String, episodeGuid: String, positionSec: Int64, createdAt: Int64?,
            changedAt: Int64
        ) {
            self.bookmarkID = bookmarkID
            self.showID = showID
            self.episodeGuid = episodeGuid
            self.positionSec = positionSec
            self.createdAt = createdAt
            self.changedAt = changedAt
        }
    }
}

/// Version 5: transcripts. Earlier versions' models are unchanged.
///
/// Which file an episode's transcript is in comes from its feed, as its chapters'
/// address does; but a new property on `Episode` would mean new versions of every
/// model related to it, so the address is kept here, with what the file said.
public enum LibrarySchemaV5: VersionedSchema {
    public static var versionIdentifier: Schema.Version { Schema.Version(5, 0, 0) }

    public static var models: [any PersistentModel.Type] { LibrarySchemaV4.models + [EpisodeTranscript.self] }

    /// An episode's transcript: a cache, not synced. There is a row for every
    /// episode whose feed names one, and its paragraphs once it has been opened.
    @Model
    public final class EpisodeTranscript {
        #Unique<EpisodeTranscript>([\.showID, \.episodeGuid])

        public var showID: String
        public var episodeGuid: String
        /// The file to read, of those the feed names (`TranscriptReader.choose`), or
        /// `madeHere` for one that Sonic made itself.
        public var url: String
        /// Sonic's own compact JSON of the paragraphs (`TranscriptCodec`); nil until read.
        @Attribute(.externalStorage) public var paragraphs: Data?

        public init(showID: String, episodeGuid: String, url: String) {
            self.showID = showID
            self.episodeGuid = episodeGuid
            self.url = url
        }
    }
}

/// Version 6: who is behind shows and episodes. Earlier versions' models are unchanged,
/// for the reason version 5 gives.
public enum LibrarySchemaV6: VersionedSchema {
    public static var versionIdentifier: Schema.Version { Schema.Version(6, 0, 0) }

    public static var models: [any PersistentModel.Type] { LibrarySchemaV5.models + [FeedCredits.self] }

    /// What a feed says of the people behind a show or in an episode, of ways to
    /// support it, and of the shows it recommends. There is a row only where it says
    /// anything.
    @Model
    public final class FeedCredits {
        #Unique<FeedCredits>([\.showID, \.episodeGuid])

        public var showID: String
        /// Empty for the show itself.
        public var episodeGuid: String
        /// `Credits`, as JSON.
        public var json: Data

        public init(showID: String, episodeGuid: String, json: Data) {
            self.showID = showID
            self.episodeGuid = episodeGuid
            self.json = json
        }
    }
}

/// Version 7: digests. Earlier versions' models are unchanged.
public enum LibrarySchemaV7: VersionedSchema {
    public static var versionIdentifier: Schema.Version { Schema.Version(7, 0, 0) }

    public static var models: [any PersistentModel.Type] { LibrarySchemaV6.models + [DigestRecord.self] }

    /// What Sonic made of an episode by listening to it (digests.json): synced, and used on
    /// every device. It is made and replaced as a whole, so the record is kept as Drive has
    /// it, with whatever a later version put in it.
    @Model
    public final class DigestRecord {
        #Unique<DigestRecord>([\.showID, \.episodeGuid])

        public var showID: String
        public var episodeGuid: String
        public var changedAt: Int64
        /// The whole record, as canonical JSON (`digest` reads it).
        public var recordJSON: String

        public init(showID: String, episodeGuid: String, changedAt: Int64, recordJSON: String) {
            self.showID = showID
            self.episodeGuid = episodeGuid
            self.changedAt = changedAt
            self.recordJSON = recordJSON
        }
    }
}

/// Version 8: what Spotify was told of. Earlier versions' models are unchanged.
public enum LibrarySchemaV8: VersionedSchema {
    public static var versionIdentifier: Schema.Version { Schema.Version(8, 0, 0) }

    public static var models: [any PersistentModel.Type] { LibrarySchemaV7.models + [SpotifySave.self] }

    /// A saved episode, or a followed show, that was looked for on Spotify to be put in the
    /// library there too. Local only: it says what this Mac has done. What Spotify is still to
    /// be told of has no row.
    @Model
    public final class SpotifySave {
        #Unique<SpotifySave>([\.showID, \.episodeGuid])

        public var showID: String
        /// Empty for the show itself.
        public var episodeGuid: String
        /// Its id on Spotify, where it is saved now; nil when it was not found there.
        public var spotifyID: String?
        /// When it was last looked for.
        public var triedAt: Int64

        public init(showID: String, episodeGuid: String, spotifyID: String?, triedAt: Int64) {
            self.showID = showID
            self.episodeGuid = episodeGuid
            self.spotifyID = spotifyID
            self.triedAt = triedAt
        }
    }
}

/// The current schema's models, by their plain names.
public typealias Show = LibrarySchemaV1.Show
public typealias Episode = LibrarySchemaV1.Episode
public typealias ListeningProgress = LibrarySchemaV1.ListeningProgress
public typealias Removal = LibrarySchemaV1.Removal
public typealias HistoryEntry = LibrarySchemaV2.HistoryEntry
public typealias QueueEntry = LibrarySchemaV2.QueueEntry
public typealias Download = LibrarySchemaV2.Download
public typealias ChapterSet = LibrarySchemaV2.ChapterSet
public typealias SavedEpisode = LibrarySchemaV3.SavedEpisode
public typealias Playlist = LibrarySchemaV3.Playlist
public typealias PlaylistItem = LibrarySchemaV3.PlaylistItem
public typealias Bookmark = LibrarySchemaV4.Bookmark
public typealias EpisodeTranscript = LibrarySchemaV5.EpisodeTranscript
public typealias FeedCredits = LibrarySchemaV6.FeedCredits
public typealias DigestRecord = LibrarySchemaV7.DigestRecord
public typealias SpotifySave = LibrarySchemaV8.SpotifySave

/// How the library's store moves between schema versions. Each new version adds
/// itself to `schemas` and a stage to `stages`.
public enum LibraryMigrationPlan: SchemaMigrationPlan {
    public static var schemas: [any VersionedSchema.Type] {
        [
            LibrarySchemaV1.self, LibrarySchemaV2.self, LibrarySchemaV3.self, LibrarySchemaV4.self,
            LibrarySchemaV5.self, LibrarySchemaV6.self, LibrarySchemaV7.self, LibrarySchemaV8.self,
        ]
    }

    public static var stages: [MigrationStage] { [v1ToV2, v2ToV3, v3ToV4, v4ToV5, v5ToV6, v6ToV7, v7ToV8] }

    /// Version 2 only adds models, so SwiftData moves the store on its own.
    static let v1ToV2 = MigrationStage.lightweight(fromVersion: LibrarySchemaV1.self, toVersion: LibrarySchemaV2.self)
    /// So does version 3.
    static let v2ToV3 = MigrationStage.lightweight(fromVersion: LibrarySchemaV2.self, toVersion: LibrarySchemaV3.self)
    /// And version 4.
    static let v3ToV4 = MigrationStage.lightweight(fromVersion: LibrarySchemaV3.self, toVersion: LibrarySchemaV4.self)
    /// And version 5.
    static let v4ToV5 = MigrationStage.lightweight(fromVersion: LibrarySchemaV4.self, toVersion: LibrarySchemaV5.self)
    /// And version 6.
    static let v5ToV6 = MigrationStage.lightweight(fromVersion: LibrarySchemaV5.self, toVersion: LibrarySchemaV6.self)
    /// And version 7.
    static let v6ToV7 = MigrationStage.lightweight(fromVersion: LibrarySchemaV6.self, toVersion: LibrarySchemaV7.self)
    /// And version 8.
    static let v7ToV8 = MigrationStage.lightweight(fromVersion: LibrarySchemaV7.self, toVersion: LibrarySchemaV8.self)
}

/// Where the library lives.
public enum LibraryStoreLocation: Sendable {
    /// On disk, in the app's Application Support folder (inside its sandbox container).
    case onDisk
    /// In memory only: for tests and previews.
    case inMemory
    /// In a store file of the caller's choosing: for migration tests.
    case file(URL)
}

extension ModelContainer {
    /// The library's container: the current schema, its migration plan, and a
    /// store named `Sonic` (Sonic.store), not SwiftData's generic default.store.
    public static func library(_ location: LibraryStoreLocation = .onDisk) throws -> ModelContainer {
        try library(location, schema: LibrarySchemaV8.self, migrationPlan: LibraryMigrationPlan.self)
    }

    /// A container for `schema`, so a test can make a store of an older version.
    static func library(
        _ location: LibraryStoreLocation, schema versioned: any VersionedSchema.Type,
        migrationPlan: (any SchemaMigrationPlan.Type)?
    ) throws -> ModelContainer {
        let schema = Schema(versionedSchema: versioned)
        let configuration: ModelConfiguration =
            switch location {
            case .onDisk: ModelConfiguration("Sonic", schema: schema, allowsSave: true)
            case .inMemory: ModelConfiguration("Sonic", schema: schema, isStoredInMemoryOnly: true, allowsSave: true)
            case .file(let url): ModelConfiguration("Sonic", schema: schema, url: url, allowsSave: true)
            }
        return try ModelContainer(for: schema, migrationPlan: migrationPlan, configurations: [configuration])
    }
}
