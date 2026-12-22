import SonicModel

/// A record's key: its key fields, compared exactly and ordered field by field
/// by code point.
public typealias RecordKey = [ExactString]

/// The six kinds of file in the Drive folder and how each is laid out: its
/// collections, record keys, sort order and timestamp fields. Mirrors
/// `tools/src/sonic_tools/kinds.py` and the Android app's `Kind`.
public enum Kind: String, CaseIterable, Sendable {
    case subscriptions
    case saved
    case progress
    case playlists
    case bookmarks
    case history

    /// The name in file names and fixtures: `subscriptions`, `history`…
    public var wireName: String { rawValue }

    /// The array holding the records, e.g. `podcasts`.
    public var records: String {
        switch self {
        case .subscriptions: "podcasts"
        case .saved, .progress: "episodes"
        case .playlists: "playlists"
        case .bookmarks: "bookmarks"
        case .history: "entries"
        }
    }

    /// The array of removal markers; nil for the add-only history.
    public var removed: String? {
        self == .history ? nil : "removed"
    }

    /// Fields that identify a record (and its marker).
    public var keyFields: [String] {
        switch self {
        case .subscriptions, .playlists, .bookmarks, .history: ["id"]
        case .saved, .progress: ["podcastId", "episodeGuid"]
        }
    }

    /// The field that orders changes: newest wins. For history, the start time.
    public var timeField: String {
        self == .history ? "startedAt" : "changedAt"
    }

    /// Known timestamp fields inside a record (and inside playlist items).
    public var recordTimestamps: [String] {
        switch self {
        case .subscriptions: ["changedAt", "subscribedAt"]
        case .saved: ["changedAt", "publishedAt", "savedAt"]
        case .progress: ["changedAt"]
        case .playlists, .bookmarks: ["changedAt", "createdAt", "publishedAt"]
        case .history: ["startedAt"]
        }
    }

    /// Keyed files merge record by record; the history file is add-only.
    public var keyed: Bool { removed != nil }

    /// Top-level fields the contract knows; any other is kept as an unknown field.
    public var knownTopLevel: Set<String> {
        var names: Set<String> = ["schemaVersion", "updatedAt", "generatedBy", records]
        if let removed { names.insert(removed) }
        if self == .history { names.insert("year") }
        return names
    }

    /// A record's (or marker's) key, or nil if a key field is missing or not a string.
    public func key(_ record: JSONObject) -> RecordKey? {
        var key: RecordKey = []
        for field in keyFields {
            guard let value = record.string(field) else { return nil }
            key.append(ExactString(value))
        }
        return key
    }

    /// The canonical order of the records array (history: start time, then id).
    public func sortKey(_ record: JSONObject) -> RecordKey? {
        guard self == .history else { return key(record) }
        guard let started = record.string("startedAt"), let id = record.string("id") else { return nil }
        return [ExactString(started), ExactString(id)]
    }

    /// The kind of a file from its name: `history-2026.json` is history.
    public static func of(fileName name: String) -> Kind? {
        guard let match = name.wholeMatch(of: fileName) else { return nil }
        return Kind(rawValue: String(match.output.1))
    }

    private nonisolated(unsafe) static let fileName =
        #/(subscriptions|saved|progress|playlists|bookmarks|history)(?:[\-.].*)?/#.matchingSemantics(.unicodeScalar)
}

extension Array where Element == ExactString {
    /// Field by field, each by code point.
    static func precedes(_ lhs: RecordKey, _ rhs: RecordKey) -> Bool {
        for (a, b) in zip(lhs, rhs) where a != b {
            return a < b
        }
        return lhs.count < rhs.count
    }
}
