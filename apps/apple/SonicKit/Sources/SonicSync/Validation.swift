import SonicModel

public enum Outcome: String, Sendable {
    case valid, invalid, newer
}

/// Which check rejected a file; the validity fixtures name it, so the apps agree.
public enum Layer: String, Sendable {
    case syntax, schema, rules
}

public struct ValidationResult: Sendable {
    public var outcome: Outcome
    public var layer: Layer?
    public var errors: [String] = []
    public var document: JSONObject?
    /// Nil when not checked; otherwise whether the bytes were already canonical.
    public var canonical: Bool?
}

/// Reading a Drive file, in the order schema/README.md gives ("Reading a
/// file"): syntax, envelope (newer files stop here), schema, then the rules a
/// schema cannot express. Mirrors `tools/src/sonic_tools/validate.py` and the
/// Android app's `Validator`.
public enum Validator {
    /// The highest schemaVersion this app understands.
    public static let supportedSchemaVersion = 1

    public static func validate(
        _ kind: Kind, bytes: [UInt8], fileYear: Int? = nil, checkCanonical: Bool = false
    ) -> ValidationResult {
        let value: JSONValue
        do {
            value = try StrictJSONParser.parse(bytes)
        } catch {
            return ValidationResult(outcome: .invalid, layer: .syntax, errors: [error.message])
        }
        var result = validate(kind, value, fileYear: fileYear)
        guard checkCanonical, result.outcome == .valid, let document = result.document else { return result }
        let canonical = Array(Normalise.write(kind, document).utf8) == bytes
        result.canonical = canonical
        if !canonical { result.errors = ["not in canonical form"] }
        return result
    }

    public static func validate(_ kind: Kind, _ value: JSONValue, fileYear: Int? = nil) -> ValidationResult {
        var envelope: [String] = []
        Schemas.envelope.check(value, "", &envelope)
        guard envelope.isEmpty, case .object(let document) = value,
            let version = document["schemaVersion"]?.numberValue
        else {
            return ValidationResult(outcome: .invalid, layer: .schema, errors: envelope)
        }
        if version.compare(to: Double(supportedSchemaVersion)) > 0 {
            return ValidationResult(outcome: .newer, errors: ["schemaVersion is newer than this app"])
        }
        var schema: [String] = []
        Schemas.of(kind).check(value, "", &schema)
        if !schema.isEmpty { return ValidationResult(outcome: .invalid, layer: .schema, errors: schema) }
        let rules = Rules.check(kind, document, fileYear: fileYear)
        if !rules.isEmpty { return ValidationResult(outcome: .invalid, layer: .rules, errors: rules) }
        return ValidationResult(outcome: .valid, document: document)
    }
}

/// The checks a JSON Schema cannot express. Assumes the document passed its schema.
enum Rules {
    static func check(_ kind: Kind, _ document: JSONObject, fileYear: Int?) -> [String] {
        // Values first: the other checks rely on timestamps that parse.
        let values = inexactNumbers(.object(document), "") + badTimestamps(kind, document)
        if !values.isEmpty { return values }
        var errors = keyErrors(kind, document)
        if kind == .playlists { errors += playlistErrors(document) }
        if kind == .history { errors += historyErrors(document, fileYear: fileYear) }
        return errors
    }

    private static func inexactNumbers(_ value: JSONValue, _ path: String) -> [String] {
        switch value {
        case .number(let number):
            number.isExactDouble ? [] : ["\(path.isEmpty ? "(root)" : path): not exactly a double"]
        case .array(let items):
            items.enumerated().flatMap { inexactNumbers($1, "\(path)/\($0)") }
        case .object(let object):
            object.members.flatMap { inexactNumbers($0.value, "\(path)/\($0.name)") }
        default:
            []
        }
    }

    private static func badTimestamps(_ kind: Kind, _ document: JSONObject) -> [String] {
        var found: [(path: String, text: String?)] = [("updatedAt", document.string("updatedAt"))]
        for (index, record) in (document.array(kind.records) ?? []).enumerated() {
            guard let record = record.objectValue else { continue }
            for name in kind.recordTimestamps.sorted() where record.contains(name) {
                found.append(("\(kind.records)/\(index)/\(name)", record.string(name)))
            }
            if kind == .playlists {
                for (itemIndex, item) in (record.array("items") ?? []).enumerated() {
                    if let published = item.objectValue?.string("publishedAt") {
                        found.append(("\(kind.records)/\(index)/items/\(itemIndex)/publishedAt", published))
                    }
                }
            }
        }
        if let name = kind.removed {
            for (index, marker) in (document.array(name) ?? []).enumerated() {
                found.append(("\(name)/\(index)/removedAt", marker.objectValue?.string("removedAt")))
            }
        }
        return found.compactMap { path, text in
            if let text, (try? Timestamps.parse(text)) != nil { return nil }
            return "\(path): not a real moment"
        }
    }

    /// Keys that appear more than once, in the order first seen.
    private static func duplicates(_ keys: [RecordKey]) -> [RecordKey] {
        var counts: [RecordKey: Int] = [:]
        var order: [RecordKey] = []
        for key in keys {
            if counts[key] == nil { order.append(key) }
            counts[key, default: 0] += 1
        }
        return order.filter { counts[$0]! > 1 }
    }

    private static func describe(_ key: RecordKey) -> String {
        "[" + key.map(\.value).joined(separator: ", ") + "]"
    }

    private static func keys(_ kind: Kind, _ items: [JSONValue]?) -> [RecordKey] {
        (items ?? []).compactMap { $0.objectValue.flatMap(kind.key) }
    }

    private static func keyErrors(_ kind: Kind, _ document: JSONObject) -> [String] {
        let recordKeys = keys(kind, document.array(kind.records))
        var errors = duplicates(recordKeys).map { "\(kind.records): key \(describe($0)) appears more than once" }
        if let name = kind.removed {
            let markerKeys = keys(kind, document.array(name))
            errors += duplicates(markerKeys).map { "\(name): key \(describe($0)) appears more than once" }
            let live = Set(recordKeys)
            var reported = Set<RecordKey>()
            for key in markerKeys where live.contains(key) && reported.insert(key).inserted {
                errors.append("key \(describe(key)) is both live and removed")
            }
        }
        return errors
    }

    private static func playlistErrors(_ document: JSONObject) -> [String] {
        (document.array("playlists") ?? []).flatMap { playlist -> [String] in
            let object = playlist.objectValue
            return duplicates(keys(.saved, object?.array("items"))).map {
                "playlist \(object?.string("id") ?? "?"): episode \(describe($0)) appears twice"
            }
        }
    }

    private static func historyErrors(_ document: JSONObject, fileYear: Int?) -> [String] {
        guard let year = document["year"]?.numberValue.map({ Int($0.double) }) else { return [] }
        var errors: [String] = []
        if let fileYear, fileYear != year { errors.append("year is \(year) but the file name says \(fileYear)") }
        for entry in document.array("entries") ?? [] {
            guard let entry = entry.objectValue, let text = entry.string("startedAt"),
                let started = try? Timestamps.parse(text)
            else { continue }
            let startedYear = started.utc.year
            if startedYear != year {
                errors.append("entry \(entry.string("id") ?? "?") started in \(startedYear), not \(year)")
            }
        }
        return errors
    }
}
