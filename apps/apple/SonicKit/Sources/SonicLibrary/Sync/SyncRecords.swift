import SonicModel
import SonicSync

/// Library rows as Drive records and back (schema/README.md, "The files"): the
/// phone's `SyncRecords`.
///
/// Each synced row keeps the members this version does not know in
/// `extrasJSON`: the record with every known field taken out, nested objects (a
/// show's `ids` and `settings`) included, so an unknown member inside them
/// survives as well. Writing a record lays the known fields over those extras.
enum SyncRecords {
    private static let showFields = [
        "id", "feedUrl", "changedAt", "subscribedAt", "title", "author", "artworkUrl", "folder",
    ]
    private static let showNested = [
        "ids": ["itunes", "podcastIndex", "spotify"],
        "settings": ["playbackSpeed", "skipIntroSec", "skipOutroSec", "autoDownload", "notifyNewEpisodes"],
    ]
    private static let episodeKey = ["podcastId", "episodeGuid"]
    private static let episodeCache = [
        "title", "podcastTitle", "feedUrl", "enclosureUrl", "publishedAt", "durationSec",
    ]
    private static let savedFields = episodeKey + episodeCache + ["changedAt", "savedAt"]
    private static let bookmarkFields =
        episodeKey + episodeCache + ["id", "positionSec", "note", "changedAt", "createdAt"]
    private static let progressFields = episodeKey + ["changedAt", "positionSec", "durationSec", "played"]
    private static let historyFields = episodeKey + ["id", "startedAt", "listenedSec", "completed", "device"]

    /// The largest whole number every platform reads exactly: 2^53.
    private static let maxSafe: Int64 = 9_007_199_254_740_992

    // MARK: - Settings newer than the table that keeps the rest

    /// The chapters a show skips. They came after the tables had been made, and stay
    /// among the fields that a version without them keeps for later ones: no new schema
    /// version is needed, and records write them back as they do the others.
    static func skipChapters(in extrasJSON: String?) -> [String] {
        guard let extrasJSON, let extras = try? StrictJSONParser.parse(extrasJSON).objectValue,
            case .array(let rules)? = extras["settings"]?.objectValue?["skipChapters"]
        else { return [] }
        return rules.compactMap { if case .string(let rule) = $0 { rule } else { nil } }
    }

    /// `extrasJSON` with these `rules` in place of the ones it has; nil when nothing is left in it.
    static func extras(_ extrasJSON: String?, skippingChapters rules: [String]) -> String? {
        var out = extrasJSON.flatMap { try? StrictJSONParser.parse($0).objectValue } ?? JSONObject()
        var settings = out["settings"]?.objectValue ?? JSONObject()
        settings["skipChapters"] = rules.isEmpty ? nil : .array(rules.map(JSONValue.string))
        out["settings"] = settings.isEmpty ? nil : .object(settings)
        return out.isEmpty ? nil : CanonicalJSON.write(out).trimmingWhitespace
    }

    // MARK: - Writing rows as records

    static func record(of show: Show) -> JSONObject {
        var known = JSONObject()
        known["id"] = .string(show.showID)
        known["feedUrl"] = .string(show.feedURL)
        known["changedAt"] = time(show.changedAt)
        known["subscribedAt"] = time(show.subscribedAt)
        known["title"] = show.title.map(JSONValue.string)
        known["author"] = show.author.map(JSONValue.string)
        known["artworkUrl"] = show.imageURL.map(JSONValue.string)
        known["folder"] = show.folder.map(JSONValue.string)
        var ids = JSONObject()
        ids["itunes"] = show.itunesID.map { .number(.of($0)) }
        ids["podcastIndex"] = show.podcastIndexID.map { .number(.of($0)) }
        ids["spotify"] = show.spotifyID.map(JSONValue.string)
        if !ids.isEmpty { known["ids"] = .object(ids) }
        var settings = JSONObject()
        settings["playbackSpeed"] = show.playbackSpeed.map { .number(.of($0)) }
        settings["skipIntroSec"] = show.skipIntroSec.map { .number(.of($0)) }
        settings["skipOutroSec"] = show.skipOutroSec.map { .number(.of($0)) }
        settings["autoDownload"] = show.autoDownload.map(JSONValue.string)
        settings["notifyNewEpisodes"] = show.notifyNewEpisodes.map(JSONValue.bool)
        if !settings.isEmpty { known["settings"] = .object(settings) }
        return overlay(known, on: show.extrasJSON)
    }

    static func record(of saved: SavedEpisode) -> JSONObject {
        var known = key(saved.ref)
        known["changedAt"] = time(saved.changedAt)
        known["savedAt"] = saved.savedAt.map(time)
        write(saved.cache, into: &known)
        return overlay(known, on: saved.extrasJSON)
    }

    static func record(of bookmark: Bookmark) -> JSONObject {
        var known = key(bookmark.ref)
        known["id"] = .string(bookmark.bookmarkID)
        known["positionSec"] = whole(bookmark.positionSec)
        known["note"] = bookmark.note.map(JSONValue.string)
        known["changedAt"] = time(bookmark.changedAt)
        known["createdAt"] = bookmark.createdAt.map(time)
        write(bookmark.cache, into: &known)
        return overlay(known, on: bookmark.extrasJSON)
    }

    static func record(of progress: ListeningProgress) -> JSONObject {
        var known = key(EpisodeRef(showID: progress.showID, guid: progress.episodeGuid))
        known["changedAt"] = time(progress.changedAt)
        known["positionSec"] = whole(progress.positionSec)
        known["durationSec"] = progress.durationSec.map(whole)
        known["played"] = .bool(progress.played)
        return overlay(known, on: progress.extrasJSON)
    }

    static func record(of entry: HistoryEntry) -> JSONObject {
        var known = key(EpisodeRef(showID: entry.showID, guid: entry.episodeGuid))
        known["id"] = .string(entry.entryID)
        known["startedAt"] = time(entry.startedAt)
        known["listenedSec"] = whole(entry.listenedSec)
        known["completed"] = entry.completed.map(JSONValue.bool)
        known["device"] = entry.device.map(JSONValue.string)
        return overlay(known, on: entry.extrasJSON)
    }

    /// `items` in play order.
    static func record(of playlist: Playlist, items: [PlaylistItem]) -> JSONObject {
        var known = JSONObject()
        known["id"] = .string(playlist.playlistID)
        known["name"] = .string(playlist.name)
        known["changedAt"] = time(playlist.changedAt)
        known["createdAt"] = playlist.createdAt.map(time)
        known["source"] = playlist.source.map(JSONValue.string)
        known["items"] = .array(
            items.filter { isValidKey($0.showID, $0.episodeGuid) }.map { item in
                var fields = key(item.ref)
                write(item.cache, into: &fields)
                return .object(overlay(fields, on: item.extrasJSON))
            })
        return overlay(known, on: playlist.extrasJSON)
    }

    static func marker(of removal: Removal, kind: Kind) -> JSONObject {
        var known =
            kind.keyFields.count == 1
            ? JSONObject([("id", .string(removal.key1))])
            : key(EpisodeRef(showID: removal.key1, guid: removal.key2))
        known["removedAt"] = time(removal.removedAt)
        return overlay(known, on: removal.extrasJSON)
    }

    // MARK: - Writing records into rows

    // Each assigns only what differs, so a record that says what the row
    // already holds saves nothing and tells no screen to redraw.

    /// Makes a show's synced part what `record` says. Its feed details (title,
    /// author, artwork) stay this Mac's when it has them: they are caches each
    /// device fills from the feed itself, and taking the record's copies would
    /// make refresh and sync overwrite each other forever. When the feed has
    /// moved, the old address's validators and last error no longer apply.
    static func apply(_ record: JSONObject, to show: Show) {
        let ids = record["ids"]?.objectValue
        let settings = record["settings"]?.objectValue
        let changedAt = milliseconds(record, "changedAt") ?? show.changedAt
        if let feedURL = record.string("feedUrl"), !feedURL.exactlyEquals(show.feedURL) {
            show.feedURL = feedURL
            show.assign(\.etag, nil)
            show.assign(\.lastModified, nil)
            show.assign(\.refreshError, nil)
        }
        show.assign(\.title, show.title ?? record.string("title"))
        show.assign(\.author, show.author ?? record.string("author"))
        show.assign(\.imageURL, show.imageURL ?? record.string("artworkUrl"))
        show.assign(\.folder, record.string("folder"))
        show.assign(\.itunesID, ids.flatMap { whole($0, "itunes") })
        show.assign(\.podcastIndexID, ids.flatMap { whole($0, "podcastIndex") })
        show.assign(\.spotifyID, ids?.string("spotify"))
        show.assign(\.playbackSpeed, settings?["playbackSpeed"]?.numberValue?.double)
        show.assign(\.skipIntroSec, settings.flatMap { whole($0, "skipIntroSec") })
        show.assign(\.skipOutroSec, settings.flatMap { whole($0, "skipOutroSec") })
        show.assign(\.autoDownload, settings?.string("autoDownload"))
        show.assign(\.notifyNewEpisodes, settings?["notifyNewEpisodes"]?.boolValue)
        show.assign(\.subscribedAt, milliseconds(record, "subscribedAt") ?? show.subscribedAt)
        show.assign(\.changedAt, changedAt)
        show.assign(\.extrasJSON, extras(of: record, known: showFields, nested: showNested))
    }

    static func apply(_ record: JSONObject, to saved: SavedEpisode) {
        saved.assign(\.savedAt, milliseconds(record, "savedAt"))
        saved.assign(\.changedAt, milliseconds(record, "changedAt") ?? saved.changedAt)
        saved.assign(\.title, record.string("title"))
        saved.assign(\.showTitle, record.string("podcastTitle"))
        saved.assign(\.feedURL, record.string("feedUrl"))
        saved.assign(\.enclosureURL, record.string("enclosureUrl"))
        saved.assign(\.publishedAt, milliseconds(record, "publishedAt"))
        saved.assign(\.durationSec, whole(record, "durationSec"))
        saved.assign(\.extrasJSON, extras(of: record, known: savedFields))
    }

    static func apply(_ record: JSONObject, to bookmark: Bookmark) {
        if let ref = ref(record) {
            bookmark.assign(\.showID, ref.showID)
            bookmark.assign(\.episodeGuid, ref.guid)
        }
        bookmark.assign(\.positionSec, whole(record, "positionSec") ?? 0)
        bookmark.assign(\.note, record.string("note"))
        bookmark.assign(\.createdAt, milliseconds(record, "createdAt"))
        bookmark.assign(\.changedAt, milliseconds(record, "changedAt") ?? bookmark.changedAt)
        bookmark.assign(\.title, record.string("title"))
        bookmark.assign(\.showTitle, record.string("podcastTitle"))
        bookmark.assign(\.feedURL, record.string("feedUrl"))
        bookmark.assign(\.enclosureURL, record.string("enclosureUrl"))
        bookmark.assign(\.publishedAt, milliseconds(record, "publishedAt"))
        bookmark.assign(\.durationSec, whole(record, "durationSec"))
        bookmark.assign(\.extrasJSON, extras(of: record, known: bookmarkFields))
    }

    static func apply(_ record: JSONObject, to progress: ListeningProgress) {
        progress.assign(\.positionSec, whole(record, "positionSec") ?? 0)
        progress.assign(\.durationSec, whole(record, "durationSec"))
        progress.assign(\.played, record["played"]?.boolValue ?? false)
        progress.assign(\.changedAt, milliseconds(record, "changedAt") ?? progress.changedAt)
        progress.assign(\.extrasJSON, extras(of: record, known: progressFields))
    }

    static func historyEntry(_ record: JSONObject) -> HistoryEntry? {
        guard let id = record.string("id"), let ref = ref(record), let startedAt = milliseconds(record, "startedAt")
        else { return nil }
        let entry = HistoryEntry(
            entryID: id, showID: ref.showID, episodeGuid: ref.guid, startedAt: startedAt,
            listenedSec: whole(record, "listenedSec") ?? 0, completed: record["completed"]?.boolValue,
            device: record.string("device"))
        entry.extrasJSON = extras(of: record, known: historyFields)
        return entry
    }

    static func apply(marker: JSONObject, to removal: Removal, kind: Kind) {
        removal.assign(\.removedAt, milliseconds(marker, "removedAt") ?? removal.removedAt)
        removal.assign(\.extrasJSON, extras(of: marker, known: kind.keyFields + ["removedAt"]))
    }

    /// The episode a record names.
    static func ref(_ record: JSONObject) -> EpisodeRef? {
        guard let showID = record.string("podcastId"), let guid = record.string("episodeGuid") else { return nil }
        return EpisodeRef(showID: showID, guid: guid)
    }

    // MARK: - Keys the contract accepts

    // A row with any other is kept on this Mac but not written to Drive, where
    // it would make the whole file invalid.

    /// A lowercase UUID.
    static func isValidID(_ id: String) -> Bool {
        let bytes = Array(id.utf8)
        guard bytes.count == 36 else { return false }
        return bytes.enumerated().allSatisfy { index, byte in
            switch index {
            case 8, 13, 18, 23: byte == UInt8(ascii: "-")
            default:
                (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(byte)
                    || (UInt8(ascii: "a")...UInt8(ascii: "f")).contains(byte)
            }
        }
    }

    static func isValidKey(_ showID: String, _ guid: String) -> Bool {
        isValidID(showID) && (1...4096).contains(guid.unicodeScalars.count)
    }

    // MARK: - Helpers

    /// Canonical text: how two copies of a record are compared, byte for byte.
    static func text(_ record: JSONObject) -> ExactString { ExactString(CanonicalJSON.write(record)) }

    private static func key(_ ref: EpisodeRef) -> JSONObject {
        JSONObject([("podcastId", .string(ref.showID)), ("episodeGuid", .string(ref.guid))])
    }

    private static func write(_ cache: EpisodeCache, into record: inout JSONObject) {
        record["title"] = cache.title.map(JSONValue.string)
        record["podcastTitle"] = cache.showTitle.map(JSONValue.string)
        record["feedUrl"] = cache.feedURL.map(JSONValue.string)
        record["enclosureUrl"] = cache.enclosureURL.map(JSONValue.string)
        record["publishedAt"] = cache.publishedAt.map(time)
        record["durationSec"] = cache.durationSec.map(whole)
    }

    private static func time(_ milliseconds: Int64) -> JSONValue {
        .string(Instant(millisecondsSinceEpoch: milliseconds).canonical)
    }

    private static func whole(_ value: Int64) -> JSONValue { .number(.of(min(max(0, value), maxSafe))) }

    private static func milliseconds(_ record: JSONObject, _ name: String) -> Int64? {
        record.string(name).flatMap { try? Timestamps.parse($0) }?.millisecondsSinceEpoch
    }

    /// A whole number of the record, clamped to what every platform reads
    /// exactly (`Int64(1e300)` would trap).
    private static func whole(_ record: JSONObject, _ name: String) -> Int64? {
        record[name]?.numberValue.map { Int64(min(max(0, $0.double), Double(maxSafe))) }
    }

    /// `known` laid over the row's extras.
    private static func overlay(_ known: JSONObject, on extrasJSON: String?) -> JSONObject {
        guard let extrasJSON, let extras = try? StrictJSONParser.parse(extrasJSON).objectValue else { return known }
        return overlay(known, on: extras)
    }

    /// Nested objects are combined, so unknown members inside them stay.
    private static func overlay(_ known: JSONObject, on extras: JSONObject) -> JSONObject {
        var out = extras
        for (name, value) in known.members {
            if let under = out[name]?.objectValue, let object = value.objectValue {
                out[name] = .object(overlay(object, on: under))
            } else {
                out[name] = value
            }
        }
        return out
    }

    /// The members of `record` this version does not know, as canonical JSON; nil when there are none.
    static func extras(of record: JSONObject, known: [String], nested: [String: [String]] = [:]) -> String? {
        var out = record.without(known)
        for (name, inner) in nested {
            guard let object = out[name]?.objectValue else {
                out[name] = nil
                continue
            }
            let unknown = object.without(inner)
            out[name] = unknown.isEmpty ? nil : .object(unknown)
        }
        return out.isEmpty ? nil : CanonicalJSON.write(out).trimmingWhitespace
    }
}
