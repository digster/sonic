import CryptoKit
import Foundation
import SonicModel
import SonicSync
import SwiftData

// This Mac's side of sync: the library read as Drive documents, and a merged
// document written back. The phone's `LocalSyncData` (`:core:data`).

/// One Drive document's worth of this Mac's data, as read at one moment.
///
/// It remembers each record as it was read. Applying a merge changes only the
/// keys whose merged state differs, and skips any key that changed here since
/// (a position the player saved mid-sync, an unfollow): the merge did not see
/// that change, so writing over it would lose it. The next sync merges it.
struct SyncSnapshot: Sendable {
    /// One key: its record and its removal marker, each as canonical text.
    struct KeyState: Equatable, Sendable {
        var record: ExactString?
        var marker: ExactString?
    }

    let kind: Kind
    /// The document without its header (`updatedAt`, `generatedBy`), ready to merge.
    let document: JSONObject
    /// Keyed files: every key held, as a record or a marker.
    fileprivate(set) var states: [RecordKey: KeyState] = [:]
    /// The history file: the entries held, by id.
    fileprivate(set) var historyIDs: Set<ExactString> = []

    /// The records held (history: entries), not counting removal markers.
    var recordKeys: Set<RecordKey> {
        kind == .history ? Set(historyIDs.map { [$0] }) : Set(states.filter { $0.value.record != nil }.keys)
    }
}

/// What applying a merged document did.
struct AppliedMerge: Sendable, Equatable {
    /// Keys left alone because they changed here during the sync.
    var skipped = 0
    /// Shows to read from their feeds: new here, or moved to a new address.
    var toRefresh: [String] = []
}

extension LibraryStore {
    /// The years a history file may have (schema/history.schema.json).
    static let historyYears = 2000...9999

    /// The UTC years this Mac has history for; one file each.
    func syncHistoryYears() throws -> Set<Int> {
        var descriptor = FetchDescriptor<HistoryEntry>()
        descriptor.propertiesToFetch = [\.startedAt]
        let years = try modelContext.fetch(descriptor).map { Instant(millisecondsSinceEpoch: $0.startedAt).utc.year }
        return Set(years).filter(Self.historyYears.contains)
    }

    /// Reads one document. `topLevel` holds the file's unknown top-level fields
    /// from the last sync, which this Mac keeps for the file but has no table
    /// for (schema/README.md, "Unknown fields"). `year` is a history file's.
    func syncSnapshot(_ kind: Kind, year: Int? = nil, topLevel: JSONObject? = nil) throws -> SyncSnapshot {
        var document = (topLevel ?? JSONObject()).without(Array(kind.knownTopLevel))
        document["schemaVersion"] = .number(.of(1))
        guard let removed = kind.removed else {
            return try historySnapshot(year: year ?? 0, document: document)
        }
        let records = try syncRecords(kind)
        let markers = try removals(of: kind).values.map { SyncRecords.marker(of: $0, kind: kind) }
        document[kind.records] = .array(records.map(JSONValue.object))
        document[removed] = .array(markers.map(JSONValue.object))
        var states: [RecordKey: SyncSnapshot.KeyState] = [:]
        for record in records { states[kind.key(record)!, default: .init()].record = SyncRecords.text(record) }
        for marker in markers { states[kind.key(marker)!, default: .init()].marker = SyncRecords.text(marker) }
        return SyncSnapshot(kind: kind, document: document, states: states)
    }

    private func historySnapshot(year: Int, document: JSONObject) throws -> SyncSnapshot {
        guard let from = Instant(year: year, month: 1, day: 1)?.millisecondsSinceEpoch else {
            preconditionFailure("a history snapshot needs its year")
        }
        // The last year has no next one to stop at.
        let until = Instant(year: year + 1, month: 1, day: 1)?.millisecondsSinceEpoch ?? .max
        let entries = try modelContext.fetch(
            FetchDescriptor<HistoryEntry>(predicate: #Predicate { $0.startedAt >= from && $0.startedAt < until })
        ).filter {
            SyncRecords.isValidID($0.entryID) && SyncRecords.isValidKey($0.showID, $0.episodeGuid)
        }
        var document = document
        document["year"] = .number(.of(year))
        document[Kind.history.records] = .array(entries.map { .object(SyncRecords.record(of: $0)) })
        return SyncSnapshot(
            kind: .history, document: document, historyIDs: Set(entries.map { ExactString($0.entryID) }))
    }

    /// Writes `merged` (the merge of `snapshot` with Drive's copy) into the library, in one save.
    func applySync(_ merged: JSONObject, over snapshot: SyncSnapshot) throws -> AppliedMerge {
        let kind = snapshot.kind
        guard let removed = kind.removed else { return try addHistory(merged, besides: snapshot.historyIDs) }
        let records = Self.byKey(merged.array(kind.records), kind)
        let markers = Self.byKey(merged.array(removed), kind)
        // Read again, whole, in this same turn of the actor: what differs from
        // the snapshot changed here meanwhile. One pass over the table, rather
        // than a look-up per key, keeps a first connect with thousands quick.
        let current = try syncSnapshot(kind).states
        var applied = AppliedMerge()
        var changes: [(key: RecordKey, record: Bool, marker: Bool)] = []
        for key in Set(snapshot.states.keys).union(records.keys).union(markers.keys) {
            let target = SyncSnapshot.KeyState(
                record: records[key].map(SyncRecords.text), marker: markers[key].map(SyncRecords.text))
            let before = snapshot.states[key] ?? .init()
            guard target != before else { continue }
            guard (current[key] ?? .init()) == before else {
                applied.skipped += 1
                continue
            }
            changes.append((key, target.record != before.record, target.marker != before.marker))
        }
        try saving(fromSync: true) {
            // Every look-up comes before the first write: a fetch over a
            // context full of unsaved rows goes through them all.
            let rows = try syncRows(kind, writing: changes.map(\.key))
            for change in changes {
                if change.record, let show = try write(records[change.key], for: change.key, kind, rows) {
                    applied.toRefresh.append(show)
                }
                if change.marker { write(marker: markers[change.key], for: change.key, kind, rows) }
            }
        }
        if applied.skipped > 0 {
            SonicLog.sync.info(
                "\(kind.wireName, privacy: .public): \(applied.skipped) changed here during the sync; merged next time")
        }
        applied.toRefresh.sort { ExactString($0) < ExactString($1) }
        return applied
    }

    /// History is add-only: the entries this Mac lacks go in; nothing is changed or removed.
    private func addHistory(_ merged: JSONObject, besides held: Set<ExactString>) throws -> AppliedMerge {
        try saving(fromSync: true) {
            for record in (merged.array(Kind.history.records) ?? []).compactMap(\.objectValue) {
                guard let id = record.string("id"), !held.contains(ExactString(id)),
                    let entry = SyncRecords.historyEntry(record)
                else { continue }
                modelContext.insert(entry)
            }
        }
        return AppliedMerge()
    }

    /// A digest of everything this Mac would sync. Sync started by a change
    /// compares it with the one taken after the last sync, so writes that change
    /// nothing Drive carries (a refresh's bookkeeping, sync's own writes) cost no request.
    func syncFingerprint() throws -> String {
        var digest = SHA256()
        func add(_ snapshot: SyncSnapshot) {
            // In canonical order: a fetch without a sort comes in any order.
            digest.update(data: Data(Normalise.write(snapshot.kind, snapshot.document).utf8))
        }
        for kind in Kind.merged { add(try syncSnapshot(kind)) }
        for year in try syncHistoryYears().sorted() { add(try syncSnapshot(.history, year: year)) }
        return digest.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// Stamps every followed show as changed now ("keep my shows"): when Drive's
    /// list would unfollow them all and the owner keeps them, this makes this
    /// Mac's records the newest, so the next sync puts them back on Drive.
    func restampShows(now: Int64) throws {
        try saving {
            for show in try modelContext.fetch(FetchDescriptor<Show>()) { show.changedAt = now }
        }
    }

    // MARK: - Rows

    private func syncRecords(_ kind: Kind) throws -> [JSONObject] {
        switch kind {
        case .subscriptions:
            try modelContext.fetch(FetchDescriptor<Show>())
                .filter { SyncRecords.isValidID($0.showID) }.map(SyncRecords.record)
        case .saved:
            try modelContext.fetch(FetchDescriptor<SavedEpisode>())
                .filter { SyncRecords.isValidKey($0.showID, $0.episodeGuid) }.map(SyncRecords.record)
        case .progress:
            try modelContext.fetch(FetchDescriptor<ListeningProgress>())
                .filter { SyncRecords.isValidKey($0.showID, $0.episodeGuid) }.map(SyncRecords.record)
        case .playlists:
            try playlistRecords()
        case .bookmarks:
            try modelContext.fetch(FetchDescriptor<Bookmark>())
                .filter { SyncRecords.isValidID($0.bookmarkID) && SyncRecords.isValidKey($0.showID, $0.episodeGuid) }
                .map(SyncRecords.record)
        case .digests:
            try modelContext.fetch(FetchDescriptor<DigestRecord>())
                .filter { SyncRecords.isValidKey($0.showID, $0.episodeGuid) }.compactMap(\.record)
        case .transcripts:
            preconditionFailure("a transcript's file is no part of a merge")
        case .history:
            preconditionFailure("history is read by year")
        }
    }

    private func playlistRecords() throws -> [JSONObject] {
        let items = Dictionary(
            grouping: try modelContext.fetch(FetchDescriptor<PlaylistItem>(sortBy: [SortDescriptor(\.position)])),
            by: { ExactString($0.playlistID) })
        return try modelContext.fetch(FetchDescriptor<Playlist>())
            .filter { SyncRecords.isValidID($0.playlistID) }
            .map { SyncRecords.record(of: $0, items: items[ExactString($0.playlistID)] ?? []) }
    }

    /// The removal markers of one file that the contract accepts, by key.
    private func removals(of kind: Kind) throws -> [RecordKey: Removal] {
        let name = kind.rawValue
        var rows: [RecordKey: Removal] = [:]
        for removal in try modelContext.fetch(FetchDescriptor<Removal>(predicate: #Predicate { $0.kind == name })) {
            if kind.keyFields.count == 1 {
                guard SyncRecords.isValidID(removal.key1) else { continue }
                rows[[ExactString(removal.key1)]] = removal
            } else {
                guard SyncRecords.isValidKey(removal.key1, removal.key2) else { continue }
                rows[[ExactString(removal.key1), ExactString(removal.key2)]] = removal
            }
        }
        return rows
    }

    private static func byKey(_ items: [JSONValue]?, _ kind: Kind) -> [RecordKey: JSONObject] {
        var byKey: [RecordKey: JSONObject] = [:]
        for item in (items ?? []).compactMap(\.objectValue) {
            if let key = kind.key(item) { byKey[key] = item }
        }
        return byKey
    }
}

// MARK: - Writing a merge

/// The rows a merge of one kind may touch, looked up once.
private struct SyncRows {
    var shows: [RecordKey: Show] = [:]
    var saved: [RecordKey: SavedEpisode] = [:]
    var progress: [RecordKey: ListeningProgress] = [:]
    /// The episodes that progress records name, for linking.
    var episodes: [RecordKey: Episode] = [:]
    var playlists: [RecordKey: Playlist] = [:]
    var bookmarks: [RecordKey: Bookmark] = [:]
    var digests: [RecordKey: DigestRecord] = [:]
    /// The transcripts there are of episodes with a digest.
    var transcripts: [RecordKey: EpisodeTranscript] = [:]
    var removals: [RecordKey: Removal] = [:]
}

extension LibraryStore {
    private func syncRows(_ kind: Kind, writing keys: [RecordKey]) throws -> SyncRows {
        func byKey<Row: PersistentModel>(_ key: (Row) -> RecordKey) throws -> [RecordKey: Row] {
            Dictionary(
                try modelContext.fetch(FetchDescriptor<Row>()).map { (key($0), $0) }, uniquingKeysWith: { $1 })
        }
        var rows = SyncRows()
        rows.removals = try removals(of: kind)
        switch kind {
        case .subscriptions:
            rows.shows = try byKey { [ExactString($0.showID)] }
        case .saved:
            rows.saved = try byKey { [ExactString($0.showID), ExactString($0.episodeGuid)] }
        case .progress:
            rows.progress = try byKey { [ExactString($0.showID), ExactString($0.episodeGuid)] }
            rows.episodes = try episodes(keys)
        case .playlists:
            rows.playlists = try byKey { [ExactString($0.playlistID)] }
        case .bookmarks:
            rows.bookmarks = try byKey { [ExactString($0.bookmarkID)] }
        case .digests:
            rows.digests = try byKey { [ExactString($0.showID), ExactString($0.episodeGuid)] }
            rows.transcripts = try byKey { [ExactString($0.showID), ExactString($0.episodeGuid)] }
        case .transcripts:
            preconditionFailure("a transcript's file is no part of a merge")
        case .history:
            preconditionFailure("history is add-only")
        }
        return rows
    }

    /// The episodes with these keys that are in the library, a few hundred to a query.
    private func episodes(_ keys: [RecordKey]) throws -> [RecordKey: Episode] {
        var episodes: [RecordKey: Episode] = [:]
        let guids = keys.map { $0[1].value }
        for start in stride(from: 0, to: guids.count, by: 500) {
            let some = Array(guids[start..<min(start + 500, guids.count)])
            // Another show's episode with the same guid comes along; it is filed under its own key.
            for episode in try modelContext.fetch(Episode.withGuids(some)) {
                episodes[[ExactString(episode.showID), ExactString(episode.guid)]] = episode
            }
        }
        return episodes
    }

    /// Puts the merged record in place, or removes the row when there is none.
    /// Returns the show to read from its feed, if this added or moved one.
    private func write(_ record: JSONObject?, for key: RecordKey, _ kind: Kind, _ rows: SyncRows) throws -> String? {
        switch kind {
        case .subscriptions:
            return try writeShow(record, for: key, rows)
        case .saved:
            guard let record else {
                if let row = rows.saved[key] { modelContext.delete(row) }
                return nil
            }
            let row =
                rows.saved[key]
                ?? SavedEpisode(showID: key[0].value, episodeGuid: key[1].value, savedAt: nil, changedAt: 0)
            SyncRecords.apply(record, to: row)
            if rows.saved[key] == nil { modelContext.insert(row) }
        case .progress:
            guard let record else {
                if let row = rows.progress[key] { modelContext.delete(row) }
                return nil
            }
            let row =
                rows.progress[key]
                ?? ListeningProgress(
                    showID: key[0].value, episodeGuid: key[1].value, positionSec: 0, played: false, changedAt: 0)
            SyncRecords.apply(record, to: row)
            if rows.progress[key] == nil { modelContext.insert(row) }
            // An episode not read yet is linked when its show's feed is (`storeEpisodes`).
            if row.episode == nil, let episode = rows.episodes[key] { row.episode = episode }
        case .playlists:
            try writePlaylist(record, for: key, rows)
        case .bookmarks:
            guard let record, let ref = SyncRecords.ref(record) else {
                if let row = rows.bookmarks[key] { modelContext.delete(row) }
                return nil
            }
            let row =
                rows.bookmarks[key]
                ?? Bookmark(
                    bookmarkID: key[0].value, showID: ref.showID, episodeGuid: ref.guid, positionSec: 0,
                    createdAt: nil, changedAt: 0)
            SyncRecords.apply(record, to: row)
            if rows.bookmarks[key] == nil { modelContext.insert(row) }
        case .digests:
            writeDigest(record, for: key, rows)
        case .transcripts:
            preconditionFailure("a transcript's file is no part of a merge")
        case .history:
            preconditionFailure("history is add-only")
        }
        return nil
    }

    private func writeDigest(_ record: JSONObject?, for key: RecordKey, _ rows: SyncRows) {
        let transcript = rows.transcripts[key]
        guard let record else {
            if let row = rows.digests[key] { modelContext.delete(row) }
            if let transcript, transcript.isMade { modelContext.delete(transcript) }
            return
        }
        if let row = rows.digests[key] {
            row.assign(record)
        } else {
            modelContext.insert(DigestRecord(record, showID: key[0].value, episodeGuid: key[1].value))
        }
        // Another device made this transcript: it is fetched when it is opened.
        if record["hasTranscript"]?.boolValue == true {
            if let transcript, transcript.isMade {
                transcript.url = EpisodeTranscript.madeElsewhere
                transcript.paragraphs = nil
            } else if transcript == nil {
                modelContext.insert(
                    EpisodeTranscript(
                        showID: key[0].value, episodeGuid: key[1].value, url: EpisodeTranscript.madeElsewhere))
            }
        }
    }

    private func writeShow(_ record: JSONObject?, for key: RecordKey, _ rows: SyncRows) throws -> String? {
        let showID = key[0].value
        guard let record, let feedURL = record.string("feedUrl") else {
            if let show = rows.shows[key] {
                // As unfollowing here does: progress and saves stay, they are the owner's.
                modelContext.delete(show)
                try removeTranscripts(of: showID)
                try removeCredits(of: showID)
                SonicLog.sync.info("unfollowed \(showID, privacy: .public) (from Drive)")
            }
            return nil
        }
        if let show = rows.shows[key] {
            let hasMoved = !show.feedURL.exactlyEquals(feedURL)
            SyncRecords.apply(record, to: show)
            return hasMoved ? showID : nil
        }
        // Without a subscribedAt, followed when it last changed.
        let changedAt = record.string("changedAt").flatMap { try? Timestamps.parse($0) }?.millisecondsSinceEpoch ?? 0
        let show = Show(showID: showID, feedURL: feedURL, subscribedAt: changedAt, changedAt: changedAt)
        SyncRecords.apply(record, to: show)
        modelContext.insert(show)
        return showID
    }

    private func writePlaylist(_ record: JSONObject?, for key: RecordKey, _ rows: SyncRows) throws {
        let id = key[0].value
        guard let record = record.flatMap(PlaylistRecord.init) else {
            for item in try playlistItems(id) { modelContext.delete(item) }
            if let playlist = rows.playlists[key] { modelContext.delete(playlist) }
            return
        }
        let playlist =
            rows.playlists[key]
            ?? Playlist(playlistID: id, name: record.name, createdAt: record.createdAt, changedAt: record.changedAt)
        playlist.assign(\.name, record.name)
        playlist.assign(\.createdAt, record.createdAt)
        playlist.assign(\.changedAt, record.changedAt)
        playlist.assign(\.source, record.source)
        playlist.assign(\.extrasJSON, record.extrasJSON)
        if rows.playlists[key] == nil { modelContext.insert(playlist) }
        try replaceItems(of: id, with: record.items)
    }

    private func write(marker: JSONObject?, for key: RecordKey, _ kind: Kind, _ rows: SyncRows) {
        guard let marker else {
            if let row = rows.removals[key] { modelContext.delete(row) }
            return
        }
        let row =
            rows.removals[key]
            ?? Removal(kind: kind.rawValue, key1: key[0].value, key2: key.count > 1 ? key[1].value : "", removedAt: 0)
        SyncRecords.apply(marker: marker, to: row, kind: kind)
        if rows.removals[key] == nil { modelContext.insert(row) }
    }
}
