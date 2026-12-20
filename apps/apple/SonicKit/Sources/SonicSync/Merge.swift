import SonicModel

public enum MergeMode: String, Sendable {
    case sync
    case firstConnect = "first-connect"
}

/// A merge result the owner confirms before it is applied.
public enum Guard: String, Sendable {
    /// The merge would leave no followed shows on a device that had some.
    case confirmEmptyLibrary = "confirm-empty-library"
}

public struct MergeResult: Sendable {
    /// The merged file without `updatedAt` and `generatedBy`, in canonical shape.
    public let document: JSONObject
    /// True when Drive's copy is missing or differs and must be replaced.
    public let uploadNeeded: Bool
    public let guardRequired: Guard?
}

/// Merging a device's data with Drive's file (schema/README.md, "Merging").
/// Mirrors `tools/src/sonic_tools/merge.py` and the Android app's `Merge`; the
/// fixtures in schema/fixtures/merge hold all three to the same results.
///
/// Keyed files: per key, the latest of the local and remote record and marker
/// wins; on equal times a marker beats a record, then the greater canonical
/// text (by code point, which is UTF-8 byte order). Markers older than 90 days
/// are dropped. First connect removes nothing: a record that would lose to a
/// marker is kept and restamped with now. History is the union of both sides
/// by id. Unknown top-level fields come from the remote file, else from the
/// local data.
public enum Merge {
    public static let markerLifetimeDays: Int64 = 90

    /// Fields each writer sets for itself; a merge leaves them out.
    private static let header = ["updatedAt", "generatedBy"]

    private struct Candidate {
        let item: JSONObject
        let time: Instant
        let isMarker: Bool
        let text: ExactString

        init(item: JSONObject, time: Instant, isMarker: Bool) {
            self.item = item
            self.time = time
            self.isMarker = isMarker
            text = ExactString(CanonicalJSON.write(item))
        }

        /// Later time wins; on a tie a marker beats a record; then the greater canonical text.
        func ranksBelow(_ other: Candidate) -> Bool {
            if time != other.time { return time < other.time }
            if isMarker != other.isMarker { return !isMarker }
            return text < other.text
        }
    }

    /// Merges `local` (nil when the device holds nothing of this kind) with `remote`
    /// (nil when the file is missing on Drive). Both must have passed validation.
    public static func merge(
        _ kind: Kind, local: JSONObject?, remote: JSONObject?, now: Instant, mode: MergeMode = .sync
    ) -> MergeResult {
        let localBody = body(kind, local)
        let remoteBody = body(kind, remote)
        var merged = JSONObject([("schemaVersion", .number(.of(1)))])
        for (name, value) in (remote != nil ? remoteBody : localBody).members
        where !kind.knownTopLevel.contains(name) {
            merged[name] = value
        }
        if let removed = kind.removed {
            let (records, markers) = mergeKeyed(kind, localBody, remoteBody, now: now, mode: mode)
            merged[kind.records] = .array(records.map(JSONValue.object))
            merged[removed] = .array(markers.map(JSONValue.object))
        } else {
            let years = Set([localBody, remoteBody].compactMap { $0["year"]?.numberValue?.double })
            precondition(years.count == 1, "history files disagree on the year or lack one: \(years)")
            merged["year"] = localBody["year"] ?? remoteBody["year"]
            merged[kind.records] = .array(mergeHistory(localBody, remoteBody).map(JSONValue.object))
        }
        let document = Normalise.document(kind, merged)
        let upload = remote == nil || CanonicalJSON.write(document) != CanonicalJSON.write(remoteBody)
        let emptied =
            kind == .subscriptions && !(localBody.array("podcasts") ?? []).isEmpty
            && (document.array("podcasts") ?? []).isEmpty
        return MergeResult(
            document: document, uploadNeeded: upload, guardRequired: emptied ? .confirmEmptyLibrary : nil)
    }

    /// A normalised copy without the per-writer header fields; empty for a missing side.
    private static func body(_ kind: Kind, _ document: JSONObject?) -> JSONObject {
        guard let document else { return JSONObject() }
        return Normalise.document(kind, document).without(header)
    }

    private static func candidates(_ kind: Kind, _ body: JSONObject) -> [(RecordKey, Candidate)] {
        func read(_ items: [JSONValue]?, timeField: String, isMarker: Bool) -> [(RecordKey, Candidate)] {
            (items ?? []).compactMap { value in
                // Validation guarantees the key and the time; anything else is skipped.
                guard let item = value.objectValue, let key = kind.key(item),
                    let text = item.string(timeField), let time = try? Timestamps.parse(text)
                else { return nil }
                return (key, Candidate(item: item, time: time, isMarker: isMarker))
            }
        }
        return read(body.array(kind.records), timeField: kind.timeField, isMarker: false)
            + read(body.array(kind.removed ?? ""), timeField: "removedAt", isMarker: true)
    }

    private static func mergeKeyed(
        _ kind: Kind, _ local: JSONObject, _ remote: JSONObject, now: Instant, mode: MergeMode
    ) -> (records: [JSONObject], markers: [JSONObject]) {
        var order: [RecordKey] = []
        var byKey: [RecordKey: [Candidate]] = [:]
        for (key, candidate) in candidates(kind, local) + candidates(kind, remote) {
            if byKey[key] == nil { order.append(key) }
            byKey[key, default: []].append(candidate)
        }
        let cutoff = now.adding(days: -markerLifetimeDays)
        var records: [JSONObject] = []
        var markers: [JSONObject] = []
        for key in order {
            let all = byKey[key]!
            let winner = all.max { $0.ranksBelow($1) }!
            if winner.isMarker, mode == .firstConnect,
                let newest = all.filter({ !$0.isMarker }).max(by: { $0.ranksBelow($1) })
            {
                // Nothing is removed on first connect: keep the newest record and
                // restamp it, so the other device keeps it as well.
                records.append(newest.item.with(kind.timeField, .string(now.canonical)))
                continue
            }
            if !winner.isMarker {
                records.append(winner.item)
            } else if winner.time >= cutoff {
                markers.append(winner.item)  // an expired marker is dropped
            }
        }
        return (records, markers)
    }

    private static func mergeHistory(_ local: JSONObject, _ remote: JSONObject) -> [JSONObject] {
        var order: [ExactString] = []
        var byID: [ExactString: JSONObject] = [:]
        for value in (local.array("entries") ?? []) + (remote.array("entries") ?? []) {
            guard let entry = value.objectValue, let id = entry.string("id").map(ExactString.init) else { continue }
            guard let current = byID[id] else {
                order.append(id)
                byID[id] = entry
                continue
            }
            // Entries never change; on a clash keep the same survivor on every device.
            if ExactString(CanonicalJSON.write(entry)) > ExactString(CanonicalJSON.write(current)) {
                byID[id] = entry
            }
        }
        return order.map { byID[$0]! }
    }
}
