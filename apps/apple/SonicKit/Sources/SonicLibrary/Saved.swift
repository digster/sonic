import Foundation
import SonicModel
import SonicSync
import SwiftData

// Saved episodes (saved.json): the phone's `SavedRepository` (`:core:data`).

extension LibraryStore {
    /// Saves episodes in one go, each with a copy of its details. One already
    /// saved stays as it is, so saving again is no change for sync. Returns how
    /// many were not saved before.
    ///
    /// Saved lists the newest first, so each is stamped a millisecond before
    /// the one ahead of it: a playlist's episodes stay in the playlist's order.
    func save(_ refs: [EpisodeRef], now: Int64) throws -> Int {
        let saved = try savedRefs(among: refs)
        // Every look-up comes before the first insert: a fetch goes through all
        // that is not saved yet, which adds up over a long list.
        let new = try QueueOrder.distinct(refs).filter { !saved.contains($0) }.map { ($0, try detailsToCache(of: $0)) }
        guard !new.isEmpty else { return 0 }
        try saving {
            for (ref, _) in new { try clearRemoval(.saved, ref.showID, ref.guid) }
            for (offset, (ref, details)) in new.enumerated() {
                let record = SavedEpisode(
                    showID: ref.showID, episodeGuid: ref.guid, savedAt: now - Int64(offset), changedAt: now)
                record.apply(details)
                modelContext.insert(record)
            }
        }
        return new.count
    }

    /// Unsaves episodes, leaving removal markers for sync.
    func unsave(_ refs: [EpisodeRef], now: Int64) throws {
        let wanted = Set(refs)
        let records = try modelContext.fetch(SavedEpisode.withGuids(refs.map(\.guid))).filter {
            wanted.contains($0.ref)
        }
        guard !records.isEmpty else { return }
        try saving {
            for record in records {
                try markRemoved(.saved, record.showID, record.episodeGuid, now: now)
                modelContext.delete(record)
            }
        }
    }

    private func savedRefs(among refs: [EpisodeRef]) throws -> Set<EpisodeRef> {
        Set(try modelContext.fetch(SavedEpisode.withGuids(refs.map(\.guid))).map(\.ref))
    }
}

extension Library {
    /// Saves an episode, or takes it out of Saved.
    public func setSaved(_ ref: EpisodeRef, _ saved: Bool) async throws {
        try await setSaved([ref], saved)
    }

    /// Saves episodes together, or takes them out of Saved. The first of them
    /// ends up first in Saved.
    public func setSaved(_ refs: [EpisodeRef], _ saved: Bool) async throws {
        let now = clock.now().millisecondsSinceEpoch
        if saved {
            let count = try await store.save(refs, now: now)
            SonicLog.app.info("saved \(count) of \(refs.count) episodes")
        } else {
            try await store.unsave(refs, now: now)
            SonicLog.app.info("unsaved \(refs.count) episodes")
        }
    }

    /// Saves every episode of a playlist, in its order.
    public func savePlaylistEpisodes(_ id: String) async throws {
        try await setSaved(try await store.playlistRefs(id), true)
    }
}
