import SonicModel

/// Brings a Drive file into canonical shape before writing or comparing: known
/// timestamps in canonical form, records and markers in canonical order.
/// Unknown fields are left as they are; the canonical writer fixes key order
/// and number form everywhere. Mirrors `normalise` in
/// `tools/src/sonic_tools/canonical.py`, including its tolerance of malformed
/// input, which the validator reports.
public enum Normalise {
    public static func document(_ kind: Kind, _ document: JSONObject) -> JSONObject {
        var members = document
        members.canonicaliseTimestamp("updatedAt")
        if let records = members.array(kind.records) {
            let fixed = records.map { record -> JSONValue in
                guard var object = record.objectValue else { return record }
                object = object.canonicalisingTimestamps(kind.recordTimestamps)
                if kind == .playlists, let items = object.array("items") {
                    // Playlist items keep their play order.
                    object["items"] = .array(
                        items.map { item in
                            item.objectValue.map { .object($0.canonicalisingTimestamps(["publishedAt"])) } ?? item
                        })
                }
                return .object(object)
            }
            members[kind.records] = .array(sorted(fixed, by: kind.sortKey))
        }
        if let name = kind.removed, let markers = members.array(name) {
            let fixed = markers.map { marker in
                marker.objectValue.map { .object($0.canonicalisingTimestamps(["removedAt"])) } ?? marker
            }
            members[name] = .array(sorted(fixed, by: kind.key))
        }
        return members
    }

    /// The canonical text of a whole Drive file.
    public static func write(_ kind: Kind, _ document: JSONObject) -> String {
        CanonicalJSON.write(Self.document(kind, document))
    }

    /// Sorts by `key` (code point order, field by field); leaves malformed arrays as they are.
    private static func sorted(_ items: [JSONValue], by key: (JSONObject) -> RecordKey?) -> [JSONValue] {
        var keyed: [(RecordKey, JSONValue)] = []
        for item in items {
            guard let object = item.objectValue, let itemKey = key(object) else { return items }
            keyed.append((itemKey, item))
        }
        // A stable sort, so equal keys (which validation rejects) keep their order.
        return keyed.enumerated()
            .sorted { a, b in
                if a.element.0 != b.element.0 { return RecordKey.precedes(a.element.0, b.element.0) }
                return a.offset < b.offset
            }
            .map(\.element.1)
    }
}

extension JSONObject {
    /// Rewrites a timestamp member in canonical form; leaves anything unreadable alone.
    fileprivate mutating func canonicaliseTimestamp(_ name: String) {
        guard let text = string(name), let canonical = try? Timestamps.canonical(text) else { return }
        self[name] = .string(canonical)
    }

    fileprivate func canonicalisingTimestamps(_ names: [String]) -> JSONObject {
        var copy = self
        for name in names {
            copy.canonicaliseTimestamp(name)
        }
        return copy
    }
}
