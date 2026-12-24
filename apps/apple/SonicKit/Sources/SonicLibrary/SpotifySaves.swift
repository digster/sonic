import Foundation
import SonicModel
import SwiftData

// Saved episodes on their way to Spotify. What is to be sent is worked out from Saved rather
// than queued: an episode saved offline, or on another device and brought by sync, is found
// the next time anybody asks.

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

/// What came of looking for a saved episode on Spotify.
public struct SpotifySaveResult: Sendable, Equatable {
    public let ref: EpisodeRef
    /// Where it is saved now; nil when Spotify does not have it.
    public let spotifyID: String?

    public init(ref: EpisodeRef, spotifyID: String?) {
        self.ref = ref
        self.spotifyID = spotifyID
    }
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

    /// The episode's key.
    public var ref: EpisodeRef { EpisodeRef(showID: showID, guid: episodeGuid) }
}

extension LibraryStore {
    /// Spotify can take hours to list an episode its feed has, so one that was not found is
    /// looked for again: once a day, for a week after it was saved.
    private static let lookAgainAfter: Int64 = 24 * 3_600_000
    private static let givingUpAfter: Int64 = 7 * 24 * 3_600_000

    /// The episodes saved since `since` that Spotify is to be told of, the first saved first.
    func unsentSaves(since: Int64, now: Int64) throws -> [UnsentSave] {
        let saved = try modelContext.fetch(SavedEpisode.all())
        let tried = Dictionary(
            try modelContext.fetch(FetchDescriptor<SpotifySave>()).map { ($0.ref, $0) }, uniquingKeysWith: { $1 })
        // One taken out of Saved is forgotten, so that saving it again sends it again.
        let kept = Set(saved.map(\.ref))
        try saving {
            for (ref, record) in tried where !kept.contains(ref) { modelContext.delete(record) }
        }
        return try saved.reversed().filter { episode in
            guard let savedAt = episode.savedAt, savedAt >= since else { return false }
            guard let record = tried[episode.ref] else { return true }
            return record.spotifyID == nil && now - record.triedAt >= Self.lookAgainAfter
                && now - savedAt <= Self.givingUpAfter
        }.map { episode in
            let details = try detailsToCache(of: episode.ref)
            return UnsentSave(
                ref: episode.ref, title: details.title, showTitle: details.showTitle,
                publishedAt: details.publishedAt.map(Instant.init(millisecondsSinceEpoch:)))
        }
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
    /// The time as saved episodes are stamped with it: from then on, `unsentSaves(since:)` has them.
    public var timeOfSaving: Int64 { clock.now().millisecondsSinceEpoch }

    /// The episodes saved since `since`, here or on a device in sync, that Spotify is to be
    /// told of, the first saved first.
    public func unsentSaves(since: Int64) async throws -> [UnsentSave] {
        try await store.unsentSaves(since: since, now: timeOfSaving)
    }

    /// Keeps what came of looking for episodes on Spotify.
    public func record(_ results: [SpotifySaveResult]) async throws {
        try await store.record(results, now: timeOfSaving)
    }

    /// Forgets what Spotify was told.
    public func forgetSpotifySaves() async throws {
        try await store.forgetSpotifySaves()
    }
}
