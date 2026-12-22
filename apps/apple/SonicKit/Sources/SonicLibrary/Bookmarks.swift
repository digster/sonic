import Foundation
import SonicModel
import SonicSync
import SwiftData

// Bookmarks (bookmarks.json): the phone's `BookmarkRepository` (`:core:data`).

/// What a bookmark's note may hold.
public enum BookmarkNote {
    /// The contract's limit, in code points.
    public static let maxLength = 10_000

    /// `note` as the contract takes it: trimmed, cut at its limit, and nil when nothing is left.
    public static func cleaned(_ note: String?) -> String? {
        guard let trimmed = note?.trimmingWhitespace, !trimmed.isEmpty else { return nil }
        guard trimmed.unicodeScalars.count > maxLength else { return trimmed }
        return String(String.UnicodeScalarView(trimmed.unicodeScalars.prefix(maxLength))).trimmingWhitespace
    }
}

extension Bookmark: CachesEpisode, AssignsChanges {
    /// When it was made; for one that does not say, when it last changed.
    public var madeAt: Int64 { createdAt ?? changedAt }

    /// An episode's bookmarks, from its start to its end.
    public static func ofEpisode(_ ref: EpisodeRef) -> FetchDescriptor<Bookmark> {
        let (showID, guid) = (ref.showID, ref.guid)
        return FetchDescriptor(
            predicate: #Predicate { $0.showID == showID && $0.episodeGuid == guid },
            sortBy: [SortDescriptor(\.positionSec), SortDescriptor(\.createdAt), SortDescriptor(\.bookmarkID)])
    }

    /// In the order of `ofEpisode`'s keys, so a list and the player pick the same copy.
    public static func withGuids(_ guids: [String]) -> FetchDescriptor<Bookmark> {
        FetchDescriptor(
            predicate: #Predicate { guids.contains($0.episodeGuid) }, sortBy: [SortDescriptor(\.bookmarkID)])
    }
}

extension LibraryStore {
    func addBookmark(id: String, at positionSec: Int64, in ref: EpisodeRef, note: String?, now: Int64) throws {
        let details = try detailsToCache(of: ref)
        try saving {
            let bookmark = Bookmark(
                bookmarkID: id, showID: ref.showID, episodeGuid: ref.guid, positionSec: max(0, positionSec),
                createdAt: now, changedAt: now)
            bookmark.note = BookmarkNote.cleaned(note)
            bookmark.apply(details)
            modelContext.insert(bookmark)
        }
    }

    /// The same note again is no change for sync.
    func setNote(_ note: String?, ofBookmark id: String, now: Int64) throws {
        let note = BookmarkNote.cleaned(note)
        guard let bookmark = try bookmark(id),
            bookmark.note.map(ExactString.init) != note.map(ExactString.init)
        else { return }
        try saving {
            bookmark.note = note
            bookmark.changedAt = now
        }
    }

    func removeBookmark(_ id: String, now: Int64) throws {
        guard let bookmark = try bookmark(id) else { return }
        try saving {
            modelContext.delete(bookmark)
            try markRemoved(.bookmarks, id, now: now)
        }
    }

    private func bookmark(_ id: String) throws -> Bookmark? {
        var descriptor = FetchDescriptor<Bookmark>(predicate: #Predicate { $0.bookmarkID == id })
        descriptor.fetchLimit = 1
        return try modelContext.fetch(descriptor).first
    }
}

extension Library {
    /// Marks a moment in an episode, which can have any number of them, at the
    /// same second too. Returns the bookmark's id.
    @discardableResult
    public func addBookmark(at positionSec: Int64, in ref: EpisodeRef, note: String? = nil) async throws -> String {
        let id = UUID().uuidString.lowercased()
        try await store.addBookmark(
            id: id, at: positionSec, in: ref, note: note, now: clock.now().millisecondsSinceEpoch)
        SonicLog.app.info("bookmarked \(ref.description, privacy: .public) at \(positionSec) s")
        return id
    }

    /// Writes another note, or none.
    public func setNote(_ note: String?, ofBookmark id: String) async throws {
        try await store.setNote(note, ofBookmark: id, now: clock.now().millisecondsSinceEpoch)
    }

    /// Removes a bookmark, here and through sync on the other devices.
    public func removeBookmark(_ id: String) async throws {
        try await store.removeBookmark(id, now: clock.now().millisecondsSinceEpoch)
    }
}
