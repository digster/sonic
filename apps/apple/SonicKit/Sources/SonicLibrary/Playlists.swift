import Foundation
import SonicModel
import SonicSync
import SwiftData

// Manual playlists (playlists.json): the phone's `PlaylistRepository`
// (`:core:data`). Each playlist is one record for sync, so every change, to its
// name or its items, stamps the playlist's `changedAt`; deleting one leaves a
// removal marker so the deletion reaches other devices.

/// The names a playlist can have (schema/playlists.schema.json).
public enum PlaylistName {
    /// Counted in code points, as JSON Schema counts them.
    public static let maxLength = 200

    /// `name` without surrounding white space, or nil when the contract would
    /// refuse it: empty, or longer than `maxLength`.
    public static func cleaned(_ name: String) -> String? {
        let trimmed = name.trimmingWhitespace
        return (1...maxLength).contains(trimmed.unicodeScalars.count) ? trimmed : nil
    }
}

/// A playlist name the contract refuses.
public struct InvalidPlaylistName: LocalizedError {
    public var errorDescription: String? { "A playlist's name has 1 to \(PlaylistName.maxLength) characters." }
}

/// What importing a playlist file came to.
public enum PlaylistImportResult: Sendable, Equatable {
    /// `added` holds the playlists brought in: new ones, and ones the file had a
    /// newer copy of. `unchanged` counts those already here and as new as the file's.
    case imported(added: [ImportedPlaylist], unchanged: Int)
    /// Not a playlist file this app can read; `reason` is for the log.
    case rejected(reason: String)
    /// Written by a newer Sonic: refused rather than half read (schema/README.md).
    case newer
}

/// A playlist an import brought in.
public struct ImportedPlaylist: Sendable, Equatable {
    public let id: String
    public let name: String
    public let episodeCount: Int

    public init(id: String, name: String, episodeCount: Int) {
        self.id = id
        self.name = name
        self.episodeCount = episodeCount
    }
}

/// An episode to put in a playlist with the details known of it, for one whose
/// show may not be in the library.
public struct PlaylistEpisode: Sendable, Equatable {
    public let ref: EpisodeRef
    public let details: EpisodeCache

    public init(_ ref: EpisodeRef, details: EpisodeCache) {
        self.ref = ref
        self.details = details
    }
}

/// A playlist's order, as a pure function of the list.
public enum PlaylistOrder {
    /// `items` in the order `wanted` gives. Ones `wanted` leaves out (added
    /// meanwhile) keep their order at the end; ones it names that are gone are ignored.
    public static func reorder(_ items: [EpisodeRef], as wanted: [EpisodeRef]) -> [EpisodeRef] {
        let present = Set(items)
        let listed = QueueOrder.distinct(wanted).filter(present.contains)
        let taken = Set(listed)
        return listed + items.filter { !taken.contains($0) }
    }
}

// MARK: - Reading a playlist file

/// A playlist as a file has it: a record of playlists.json, checked by `Validator`.
struct PlaylistRecord: Sendable {
    struct Item: Sendable {
        let ref: EpisodeRef
        let cache: EpisodeCache
        let extrasJSON: String?
    }

    let id: String
    let name: String
    let changedAt: Int64
    let createdAt: Int64?
    let source: String?
    let items: [Item]
    let extrasJSON: String?

    private static let fields = ["id", "name", "changedAt", "createdAt", "source", "items"]
    private static let itemFields = [
        "podcastId", "episodeGuid", "title", "podcastTitle", "feedUrl", "enclosureUrl", "publishedAt", "durationSec",
    ]

    /// Nil only for a record the schema would have refused.
    init?(_ record: JSONObject) {
        guard let id = record.string("id"), let name = record.string("name"),
            let changedAt = Self.time(record, "changedAt")
        else { return nil }
        self.id = id
        self.name = name
        self.changedAt = changedAt
        createdAt = Self.time(record, "createdAt")
        source = record.string("source")
        extrasJSON = Self.extras(record, known: Self.fields)
        items = (record.array("items") ?? []).compactMap { value in
            guard let item = value.objectValue, let showID = item.string("podcastId"),
                let guid = item.string("episodeGuid")
            else { return nil }
            return Item(
                ref: EpisodeRef(showID: showID, guid: guid),
                cache: EpisodeCache(
                    title: item.string("title"), showTitle: item.string("podcastTitle"),
                    feedURL: item.string("feedUrl"), enclosureURL: item.string("enclosureUrl"),
                    publishedAt: Self.time(item, "publishedAt"),
                    // Whole seconds by the schema; one too large for Int64 is no length at all.
                    durationSec: item["durationSec"]?.numberValue.flatMap { Int64(exactly: $0.double) }),
                extrasJSON: Self.extras(item, known: Self.itemFields))
        }
    }

    private static func time(_ record: JSONObject, _ name: String) -> Int64? {
        record.string(name).flatMap { try? Timestamps.parse($0) }?.millisecondsSinceEpoch
    }

    /// Fields this version does not know, kept so a newer app's additions survive.
    private static func extras(_ record: JSONObject, known: [String]) -> String? {
        let unknown = record.without(known)
        return unknown.isEmpty ? nil : CanonicalJSON.write(unknown).trimmingWhitespace
    }
}

// MARK: - The store's side

extension LibraryStore {
    /// Adds a playlist holding `refs`, in order.
    func createPlaylist(id: String, name: String, adding refs: [EpisodeRef], now: Int64) throws {
        let items = try QueueOrder.distinct(refs).map { ($0, try detailsToCache(of: $0)) }
        try saving {
            modelContext.insert(Playlist(playlistID: id, name: name, createdAt: now, changedAt: now))
            for (position, (ref, details)) in items.enumerated() {
                insertItem(ref, details, in: id, at: position)
            }
        }
    }

    /// Adds a playlist brought in from elsewhere (`source`), with its episodes'
    /// details as they came. An episode listed twice is kept once.
    func createPlaylist(
        id: String, name: String, source: String, holding episodes: [PlaylistEpisode], now: Int64
    )
        throws -> Int
    {
        var seen: Set<EpisodeRef> = []
        let distinct = episodes.filter { seen.insert($0.ref).inserted }
        try saving {
            let playlist = Playlist(playlistID: id, name: name, createdAt: now, changedAt: now)
            playlist.source = source
            modelContext.insert(playlist)
            for (position, episode) in distinct.enumerated() {
                insertItem(episode.ref, episode.details, in: id, at: position)
            }
        }
        return distinct.count
    }

    /// Renames a playlist; the same name is no change.
    func renamePlaylist(_ id: String, to name: String, now: Int64) throws {
        guard let playlist = try playlist(id), !playlist.name.exactlyEquals(name) else { return }
        try saving {
            playlist.name = name
            playlist.changedAt = now
        }
    }

    /// Deletes a playlist and its items, leaving a removal marker for sync.
    func deletePlaylist(_ id: String, now: Int64) throws {
        guard let playlist = try playlist(id) else { return }
        try saving {
            for item in try playlistItems(id) { modelContext.delete(item) }
            modelContext.delete(playlist)
            try markRemoved(.playlists, id, now: now)
        }
    }

    /// Adds episodes at the end, with the details known of them. Ones already
    /// there are left where they are. Returns how many were added.
    func addToPlaylist(_ id: String, _ refs: [EpisodeRef], now: Int64) throws -> Int {
        guard let playlist = try playlist(id) else { return 0 }
        let items = try playlistItems(id)
        let present = Set(items.map(\.ref))
        let added = try QueueOrder.distinct(refs).filter { !present.contains($0) }
            .map { ($0, try detailsToCache(of: $0)) }
        guard !added.isEmpty else { return 0 }
        try saving {
            for (offset, (ref, details)) in added.enumerated() {
                insertItem(ref, details, in: id, at: items.count + offset)
            }
            playlist.changedAt = now
        }
        return added.count
    }

    /// Changes a playlist's items in one save: `change` gets their keys in order
    /// and returns the ones to keep, in their new order. The same list back is
    /// no change, so nothing is stamped.
    func editPlaylist(_ id: String, now: Int64, _ change: @Sendable ([EpisodeRef]) -> [EpisodeRef]) throws {
        guard let playlist = try playlist(id) else { return }
        let items = try playlistItems(id)
        let current = items.map(\.ref)
        let wanted = change(current)
        guard wanted != current else { return }
        try saving {
            // Rows are kept and moved, never deleted and inserted again: that
            // would put the same unique key twice in one save.
            var rows: [EpisodeRef: PlaylistItem] = [:]
            for item in items { rows[item.ref] = item }
            for (position, ref) in wanted.enumerated() {
                rows.removeValue(forKey: ref)?.assign(\.position, position)
            }
            for item in rows.values { modelContext.delete(item) }
            playlist.changedAt = now
        }
    }

    /// Brings a file's playlists in (`Library.importPlaylists` has the rules).
    func importPlaylists(_ records: [PlaylistRecord], now: Int64) throws -> (added: [ImportedPlaylist], unchanged: Int)
    {
        var added: [ImportedPlaylist] = []
        var unchanged = 0
        try saving {
            for record in records {
                let existing = try playlist(record.id)
                if let existing, existing.changedAt >= record.changedAt {
                    unchanged += 1
                    continue
                }
                let playlist =
                    existing
                    ?? Playlist(playlistID: record.id, name: record.name, createdAt: nil, changedAt: now)
                if existing == nil { modelContext.insert(playlist) }
                playlist.name = record.name
                playlist.createdAt = record.createdAt ?? now
                // Stamped now: on this Mac the import is the newest change.
                playlist.changedAt = now
                playlist.source = record.source
                playlist.extrasJSON = record.extrasJSON
                try replaceItems(of: record.id, with: record.items)
                try clearRemoval(.playlists, record.id)
                added.append(ImportedPlaylist(id: record.id, name: record.name, episodeCount: record.items.count))
            }
        }
        return (added, unchanged)
    }

    /// The episodes of a playlist that can play, in order: all of them, or those
    /// from `start` on.
    func playableItems(of id: String, from start: EpisodeRef?) throws -> [EpisodeRef] {
        var items = try playlistItems(id)[...]
        if let start { items = items.drop { $0.ref != start } }
        return try items.filter { item in
            // An address cached with the item settles it without another look-up.
            try item.enclosureURL != nil || playableRecord(showID: item.showID, guid: item.episodeGuid) != nil
        }.map(\.ref)
    }

    // MARK: Lookups and rows

    private func playlist(_ id: String) throws -> Playlist? {
        try modelContext.fetch(Playlist.withID(id)).first
    }

    func playlistItems(_ id: String) throws -> [PlaylistItem] {
        try modelContext.fetch(PlaylistItem.ofPlaylist(id))
    }

    /// A playlist's episodes, in order.
    func playlistRefs(_ id: String) throws -> [EpisodeRef] {
        try playlistItems(id).map(\.ref)
    }

    @discardableResult
    private func insertItem(
        _ ref: EpisodeRef, _ details: EpisodeCache, in id: String, at position: Int
    )
        -> PlaylistItem
    {
        let item = PlaylistItem(playlistID: id, position: position, showID: ref.showID, episodeGuid: ref.guid)
        item.apply(details)
        modelContext.insert(item)
        return item
    }

    /// Makes a playlist's items what a file says, keeping the rows of episodes
    /// that stay (see `editPlaylist`).
    func replaceItems(of id: String, with wanted: [PlaylistRecord.Item]) throws {
        var rows: [EpisodeRef: PlaylistItem] = [:]
        for item in try playlistItems(id) { rows[item.ref] = item }
        for (position, item) in wanted.enumerated() {
            let row: PlaylistItem
            if let existing = rows.removeValue(forKey: item.ref) {
                row = existing
                row.assign(\.position, position)
                row.apply(item.cache)
            } else {
                row = insertItem(item.ref, item.cache, in: id, at: position)
            }
            row.assign(\.extrasJSON, item.extrasJSON)
        }
        for item in rows.values { modelContext.delete(item) }
    }
}

extension Playlist: AssignsChanges {}
extension PlaylistItem: AssignsChanges {}

// MARK: - The library's side

extension Library {
    /// Creates a playlist, holding `refs` if any, and returns its id. Throws
    /// `InvalidPlaylistName` when `PlaylistName.cleaned` refuses the name.
    @discardableResult
    public func createPlaylist(named name: String, adding refs: [EpisodeRef] = []) async throws -> String {
        guard let name = PlaylistName.cleaned(name) else { throw InvalidPlaylistName() }
        let id = UUID().uuidString.lowercased()
        try await store.createPlaylist(id: id, name: name, adding: refs, now: clock.now().millisecondsSinceEpoch)
        SonicLog.playlists.info("created playlist \(id, privacy: .public) with \(refs.count) episodes")
        return id
    }

    /// Creates a playlist brought in from another app, named by the contract's
    /// tag for it (`source`, such as "spotify"), with what is known of its episodes.
    /// Throws `InvalidPlaylistName` as `createPlaylist` does.
    public func createPlaylist(
        named name: String, source: String, holding episodes: [PlaylistEpisode]
    ) async throws -> ImportedPlaylist {
        guard let name = PlaylistName.cleaned(name) else { throw InvalidPlaylistName() }
        let id = UUID().uuidString.lowercased()
        let count = try await store.createPlaylist(
            id: id, name: name, source: source, holding: episodes, now: clock.now().millisecondsSinceEpoch)
        SonicLog.playlists.info(
            "created playlist \(id, privacy: .public) from \(source, privacy: .public) with \(count) episodes")
        return ImportedPlaylist(id: id, name: name, episodeCount: count)
    }

    /// Renames a playlist. Throws `InvalidPlaylistName` as `createPlaylist` does.
    public func renamePlaylist(_ id: String, to name: String) async throws {
        guard let name = PlaylistName.cleaned(name) else { throw InvalidPlaylistName() }
        try await store.renamePlaylist(id, to: name, now: clock.now().millisecondsSinceEpoch)
    }

    /// Deletes a playlist. Its episodes stay in the library.
    public func deletePlaylist(_ id: String) async throws {
        try await store.deletePlaylist(id, now: clock.now().millisecondsSinceEpoch)
        SonicLog.playlists.info("deleted playlist \(id, privacy: .public)")
    }

    /// Adds episodes to the end of a playlist, each at most once. Returns how
    /// many were not in it before.
    @discardableResult
    public func addToPlaylist(_ id: String, _ refs: [EpisodeRef]) async throws -> Int {
        try await store.addToPlaylist(id, refs, now: clock.now().millisecondsSinceEpoch)
    }

    /// Takes episodes out of a playlist.
    public func removeFromPlaylist(_ id: String, _ refs: [EpisodeRef]) async throws {
        let gone = Set(refs)
        try await store.editPlaylist(id, now: clock.now().millisecondsSinceEpoch) { items in
            items.filter { !gone.contains($0) }
        }
    }

    /// Puts a playlist in `order`, the whole list as the screen shows it after a
    /// drag. Keys, not row numbers, so a change that landed meanwhile (sync's)
    /// cannot make the wrong episode move.
    public func reorderPlaylist(_ id: String, as order: [EpisodeRef]) async throws {
        try await store.editPlaylist(id, now: clock.now().millisecondsSinceEpoch) { items in
            PlaylistOrder.reorder(items, as: order)
        }
    }

    /// The episodes that play when a playlist does, in order: those with audio,
    /// from `start` on when given.
    public func playableEpisodes(ofPlaylist id: String, from start: EpisodeRef? = nil) async -> [EpisodeRef] {
        (try? await store.playableItems(of: id, from: start)) ?? []
    }

    /// Imports a playlist file, such as the one `sonic-tools spotify-import`
    /// writes. Playlists keep their ids, so importing a file again changes
    /// nothing. One already here is replaced only by a newer copy; one deleted
    /// here comes back, because importing it is a fresh choice. The file's
    /// `removed` list is ignored: an import only adds.
    public func importPlaylists(_ data: Data) async throws -> PlaylistImportResult {
        let checked = Validator.validate(.playlists, bytes: Array(data))
        switch checked.outcome {
        case .newer:
            SonicLog.playlists.warning("a playlist file from a newer Sonic was refused")
            return .newer
        case .invalid:
            let reason = checked.errors.first ?? "invalid"
            SonicLog.playlists.warning("not a playlist file: \(reason, privacy: .public)")
            return .rejected(reason: reason)
        case .valid:
            break
        }
        let records = (checked.document?.array("playlists") ?? []).compactMap(\.objectValue)
            .compactMap(PlaylistRecord.init)
        let result = try await store.importPlaylists(records, now: clock.now().millisecondsSinceEpoch)
        SonicLog.playlists.info(
            "imported playlists: \(result.added.count) added, \(result.unchanged) unchanged")
        return .imported(added: result.added, unchanged: result.unchanged)
    }
}
