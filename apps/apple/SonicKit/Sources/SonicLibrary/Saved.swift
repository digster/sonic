import Foundation
import SonicModel
import SonicSync
import SwiftData

// Saved episodes (saved.json): the phone's `SavedRepository` (`:core:data`).

extension LibraryStore {
    /// Saves an episode, with a copy of its details. One already saved stays as
    /// it is, so saving again is no change for sync.
    func save(_ ref: EpisodeRef, now: Int64) throws {
        guard try saved(ref) == nil else { return }
        let details = try detailsToCache(of: ref)
        try saving {
            let record = SavedEpisode(showID: ref.showID, episodeGuid: ref.guid, savedAt: now, changedAt: now)
            record.apply(details)
            modelContext.insert(record)
            try clearRemoval(.saved, ref.showID, ref.guid)
        }
    }

    /// Unsaves an episode, leaving a removal marker for sync.
    func unsave(_ ref: EpisodeRef, now: Int64) throws {
        guard let record = try saved(ref) else { return }
        try saving {
            modelContext.delete(record)
            try markRemoved(.saved, ref.showID, ref.guid, now: now)
        }
    }

    private func saved(_ ref: EpisodeRef) throws -> SavedEpisode? {
        try modelContext.fetch(SavedEpisode.withKey(ref)).first
    }
}

extension Library {
    /// Saves an episode, or takes it out of Saved.
    public func setSaved(_ ref: EpisodeRef, _ saved: Bool) async throws {
        let now = clock.now().millisecondsSinceEpoch
        if saved {
            try await store.save(ref, now: now)
        } else {
            try await store.unsave(ref, now: now)
        }
        SonicLog.app.info("\(saved ? "saved" : "unsaved", privacy: .public) \(ref.description, privacy: .public)")
    }
}
