import Foundation
import SonicModel
import SwiftData

// Saved episodes and followed shows on their way to Spotify. What is to be sent is worked out
// from the library rather than queued: an episode saved offline, or on another device and
// brought by sync, is found the next time anybody asks.

/// A saved episode that Spotify is still to be told of, with what finds it there.
public struct UnsentSave: Sendable, Equatable {
    public let ref: EpisodeRef
    public let title: String?
    public let showTitle: String?
    public let publishedAt: Instant?

    public init(ref: EpisodeRef, title: String?, showTitle: String?, publishedAt: Instant?) {
        self.ref = ref
        self.title = title
        self.showTitle = showTitle
        self.publishedAt = publishedAt
    }
}

/// A followed show that Spotify is still to be told of, with what finds it there: its name,
/// which others may have too, and its newest episodes, which they have not.
public struct UnsentFollow: Sendable, Equatable {
    public struct Episode: Sendable, Equatable {
        public let title: String
        public let publishedAt: Instant?

        public init(title: String, publishedAt: Instant?) {
            self.title = title
            self.publishedAt = publishedAt
        }
    }

    public let showID: String
    public let title: String
    public let newest: [Episode]

    public init(showID: String, title: String, newest: [Episode]) {
        self.showID = showID
        self.title = title
        self.newest = newest
    }
}

/// What came of looking for a saved episode or a followed show on Spotify.
public struct SpotifySaveResult: Sendable, Equatable {
    /// A show's has no guid.
    let ref: EpisodeRef
    /// What is in the library there now; nil when Spotify does not have it.
    let spotifyID: String?

    public init(ref: EpisodeRef, spotifyID: String?) {
        self.ref = ref
        self.spotifyID = spotifyID
    }

    public init(showID: String, spotifyID: String?) {
        self.init(ref: .show(showID), spotifyID: spotifyID)
    }
}

extension EpisodeRef {
    /// The key a show itself has among `SpotifySave`s.
    fileprivate static func show(_ showID: String) -> EpisodeRef { EpisodeRef(showID: showID, guid: "") }
}

extension SpotifySave {
    /// What Spotify was told of one episode, if it was looked for.
    public static func withKey(_ ref: EpisodeRef) -> FetchDescriptor<SpotifySave> {
        let (showID, guid) = (ref.showID, ref.guid)
        var descriptor = FetchDescriptor<SpotifySave>(
            predicate: #Predicate { $0.showID == showID && $0.episodeGuid == guid })
        descriptor.fetchLimit = 1
        return descriptor
    }

    /// The episode's key; a show's has no guid.
    public var ref: EpisodeRef { EpisodeRef(showID: showID, guid: episodeGuid) }
    /// Whether it is about the show itself.
    public var isShow: Bool { episodeGuid.isEmpty }
}

extension LibraryStore {
    /// Spotify can take hours to list an episode its feed has, so what was not found is
    /// looked for again: once a day, for a week after it was saved or followed.
    private static let lookAgainAfter: Int64 = 24 * 3_600_000
    private static let givingUpAfter: Int64 = 7 * 24 * 3_600_000
    /// How many of a show's episodes are enough to know it by: a daily show's last week, and more.
    private static let episodesToKnowShowBy = 10

    /// The episodes saved since `since` that Spotify is to be told of, the first saved first.
    func unsentSaves(since: Int64, now: Int64) throws -> [UnsentSave] {
        let saved = try modelContext.fetch(SavedEpisode.all())
        let tried = try triedOnSpotify(shows: false, keeping: Set(saved.map(\.ref)))
        return try saved.reversed().filter { episode in
            guard let savedAt = episode.savedAt, savedAt >= since else { return false }
            return Self.isDue(tried[episode.ref], addedAt: savedAt, now: now)
        }.map { episode in
            let details = try detailsToCache(of: episode.ref)
            return UnsentSave(
                ref: episode.ref, title: details.title, showTitle: details.showTitle,
                publishedAt: details.publishedAt.map(Instant.init(millisecondsSinceEpoch:)))
        }
    }

    /// The shows followed since `since` that Spotify is to be told of, the first followed
    /// first. One that came by sync has no episodes, nor a name, before its feed is read; it
    /// waits for that.
    func unsentFollows(since: Int64, now: Int64) throws -> [UnsentFollow] {
        let shows = try modelContext.fetch(FetchDescriptor<Show>(sortBy: [SortDescriptor(\.subscribedAt)]))
        let tried = try triedOnSpotify(shows: true, keeping: Set(shows.map { .show($0.showID) }))
        return try shows.compactMap { show in
            guard show.subscribedAt >= since, let title = show.title,
                Self.isDue(tried[.show(show.showID)], addedAt: show.subscribedAt, now: now)
            else { return nil }
            var descriptor = Episode.ofShow(show.showID)
            descriptor.fetchLimit = Self.episodesToKnowShowBy
            let newest = try modelContext.fetch(descriptor).compactMap { episode in
                episode.title.map {
                    UnsentFollow.Episode(
                        title: $0, publishedAt: episode.publishedAt.map(Instant.init(millisecondsSinceEpoch:)))
                }
            }
            return newest.isEmpty ? nil : UnsentFollow(showID: show.showID, title: title, newest: newest)
        }
    }

    /// What was looked for already, by key. What is no longer saved, or followed, is
    /// forgotten, so that doing it again sends it again.
    private func triedOnSpotify(shows: Bool, keeping kept: Set<EpisodeRef>) throws -> [EpisodeRef: SpotifySave] {
        let tried = Dictionary(
            try modelContext.fetch(FetchDescriptor<SpotifySave>()).filter { $0.isShow == shows }.map { ($0.ref, $0) },
            uniquingKeysWith: { $1 })
        try saving {
            for (ref, record) in tried where !kept.contains(ref) { modelContext.delete(record) }
        }
        return tried.filter { kept.contains($0.key) }
    }

    /// Whether something saved or followed at `addedAt` is to be looked for now.
    private static func isDue(_ record: SpotifySave?, addedAt: Int64, now: Int64) -> Bool {
        guard let record else { return true }
        return record.spotifyID == nil && now - record.triedAt >= lookAgainAfter && now - addedAt <= givingUpAfter
    }

    func record(_ results: [SpotifySaveResult], now: Int64) throws {
        try saving {
            for result in results {
                if let record = try modelContext.fetch(SpotifySave.withKey(result.ref)).first {
                    record.spotifyID = result.spotifyID
                    record.triedAt = now
                } else {
                    modelContext.insert(
                        SpotifySave(
                            showID: result.ref.showID, episodeGuid: result.ref.guid, spotifyID: result.spotifyID,
                            triedAt: now))
                }
            }
        }
    }

    func forgetSpotifySaves() throws {
        try saving {
            for record in try modelContext.fetch(FetchDescriptor<SpotifySave>()) { modelContext.delete(record) }
        }
    }
}

extension Library {
    /// The time as saved episodes and followed shows are stamped with it: from then on,
    /// `unsentSaves(since:)` and `unsentFollows(since:)` have them.
    public var timeOfSaving: Int64 { clock.now().millisecondsSinceEpoch }

    /// The episodes saved since `since`, here or on a device in sync, that Spotify is to be
    /// told of, the first saved first.
    public func unsentSaves(since: Int64) async throws -> [UnsentSave] {
        try await store.unsentSaves(since: since, now: timeOfSaving)
    }

    /// The shows followed since `since`, here or on a device in sync, that Spotify is to be
    /// told of, the first followed first.
    public func unsentFollows(since: Int64) async throws -> [UnsentFollow] {
        try await store.unsentFollows(since: since, now: timeOfSaving)
    }

    /// Keeps what came of looking for episodes and shows on Spotify.
    public func record(_ results: [SpotifySaveResult]) async throws {
        try await store.record(results, now: timeOfSaving)
    }

    /// Forgets what Spotify was told.
    public func forgetSpotifySaves() async throws {
        try await store.forgetSpotifySaves()
    }
}
