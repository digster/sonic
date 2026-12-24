import SonicModel

/// The JSON Schemas of schema/ as Swift values: the "schema" layer of validation.
///
/// Each shape mirrors one definition in schema/*.schema.json; keep them in step
/// (the Android app's `Shapes.kt` holds the same list). The semantics are JSON
/// Schema's: unknown properties are allowed; "integer" means a number with no
/// fractional part; a pattern must match the whole string (ECMA-262 `$`);
/// lengths count code points.
protocol Shape: Sendable {
    /// Appends a message for every way `value` at `path` breaks the shape.
    func check(_ value: JSONValue, _ path: String, _ errors: inout [String])
}

/// A string, optionally with a whole-string pattern and lengths in code points.
struct StringShape: Shape, @unchecked Sendable {  // Regex is immutable here.
    private let regex: Regex<AnyRegexOutput>?
    private let minLength: Int?
    private let maxLength: Int?

    init(_ pattern: String? = nil, minLength: Int? = nil, maxLength: Int? = nil) {
        // The schemas anchor with ^ and $; wholeMatch gives ECMA-262's whole-string reading,
        // where Foundation's and Java's `$` would also match before a final newline.
        regex = pattern.map { pattern in
            var body = Substring(pattern)
            if body.hasPrefix("^") { body.removeFirst() }
            if body.hasSuffix("$") { body.removeLast() }
            return try! Regex(String(body)).matchingSemantics(.unicodeScalar)
        }
        self.minLength = minLength
        self.maxLength = maxLength
    }

    func check(_ value: JSONValue, _ path: String, _ errors: inout [String]) {
        guard case .string(let text) = value else { return errors.append("\(path): not a string") }
        let length = text.unicodeScalars.count
        if let minLength, length < minLength { errors.append("\(path): shorter than \(minLength)") }
        if let maxLength, length > maxLength { errors.append("\(path): longer than \(maxLength)") }
        if let regex, (try? regex.wholeMatch(in: text)) == nil {
            errors.append("\(path): does not match its pattern")
        }
    }
}

struct NumberShape: Shape {
    let integer: Bool
    var minimum: Double?
    var maximum: Double?

    func check(_ value: JSONValue, _ path: String, _ errors: inout [String]) {
        guard case .number(let number) = value, !integer || number.isInteger else {
            return errors.append("\(path): not \(integer ? "an integer" : "a number")")
        }
        if let minimum, number.compare(to: minimum) < 0 { errors.append("\(path): below \(minimum)") }
        if let maximum, number.compare(to: maximum) > 0 { errors.append("\(path): above \(maximum)") }
    }
}

struct BooleanShape: Shape {
    func check(_ value: JSONValue, _ path: String, _ errors: inout [String]) {
        if case .bool = value { return }
        errors.append("\(path): not a boolean")
    }
}

/// An enum of strings, compared exactly.
struct EnumShape: Shape {
    let allowed: [String]

    func check(_ value: JSONValue, _ path: String, _ errors: inout [String]) {
        guard case .string(let text) = value, allowed.contains(where: { $0.exactlyEquals(text) }) else {
            return errors.append("\(path): not one of \(allowed)")
        }
    }
}

/// A numeric const (schemaVersion: 1). As in JSON Schema, 1.0 equals 1 and true does not.
struct ConstNumberShape: Shape {
    let expected: Double

    func check(_ value: JSONValue, _ path: String, _ errors: inout [String]) {
        guard case .number(let number) = value, number.compare(to: expected) == 0 else {
            return errors.append("\(path): must be \(Int(expected))")
        }
    }
}

struct ArrayShape: Shape {
    let items: any Shape

    func check(_ value: JSONValue, _ path: String, _ errors: inout [String]) {
        guard case .array(let elements) = value else { return errors.append("\(path): not an array") }
        for (index, element) in elements.enumerated() {
            items.check(element, "\(path)/\(index)", &errors)
        }
    }
}

/// An object; `allOf` in the schemas is flattened with `+`, which is equivalent here.
struct ObjectShape: Shape {
    var required: [String] = []
    /// In declaration order, so error messages come out in a stable order.
    var properties: [(name: String, shape: any Shape)] = []

    static func + (lhs: ObjectShape, rhs: ObjectShape) -> ObjectShape {
        var merged = lhs
        for name in rhs.required where !merged.required.contains(name) {
            merged.required.append(name)
        }
        for property in rhs.properties {
            if let index = merged.properties.firstIndex(where: { $0.name == property.name }) {
                merged.properties[index] = property
            } else {
                merged.properties.append(property)
            }
        }
        return merged
    }

    func check(_ value: JSONValue, _ path: String, _ errors: inout [String]) {
        let at = path.isEmpty ? "(root)" : path
        guard case .object(let object) = value else { return errors.append("\(at): not an object") }
        for name in required where !object.contains(name) {
            errors.append("\(at): '\(name)' is required")
        }
        for (name, shape) in properties {
            if let member = object[name] {
                shape.check(member, path.isEmpty ? name : "\(path)/\(name)", &errors)
            }
        }
    }
}

/// The definitions of schema/common.schema.json and the eight file schemas.
enum Schemas {
    private static let uuid = StringShape("^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$")
    private static let timestamp = StringShape(
        "^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}(\\.[0-9]+)?(Z|[+-][0-9]{2}:[0-9]{2})$")
    private static let httpURL = StringShape("^[Hh][Tt][Tt][Pp][Ss]?://[^ \\t\\r\\n]+$", maxLength: 4096)
    private static let generatedBy = StringShape("^[a-z0-9][a-z0-9.-]*/[0-9A-Za-z.+-]+$")
    private static let seconds = NumberShape(integer: true, minimum: 0)
    private static let text = StringShape()

    private static let episodeCache = ObjectShape(properties: [
        ("title", text),
        ("podcastTitle", text),
        ("feedUrl", httpURL),
        ("enclosureUrl", httpURL),
        ("publishedAt", timestamp),
        ("durationSec", seconds),
    ])
    private static let episodeKey = ObjectShape(
        required: ["podcastId", "episodeGuid"],
        properties: [("podcastId", uuid), ("episodeGuid", StringShape(minLength: 1, maxLength: 4096))])
    private static let idRemoval = ObjectShape(
        required: ["id", "removedAt"], properties: [("id", uuid), ("removedAt", timestamp)])
    private static let episodeRemoval =
        episodeKey + ObjectShape(required: ["removedAt"], properties: [("removedAt", timestamp)])

    /// The envelope: what any version satisfies (envelope.schema.json).
    static let envelope = ObjectShape(
        required: ["schemaVersion"], properties: [("schemaVersion", NumberShape(integer: true, minimum: 1))])

    private static let header = ObjectShape(
        required: ["schemaVersion", "updatedAt", "generatedBy"],
        properties: [
            ("schemaVersion", ConstNumberShape(expected: 1)),
            ("updatedAt", timestamp),
            ("generatedBy", generatedBy),
        ])

    private static let settings = ObjectShape(properties: [
        ("playbackSpeed", NumberShape(integer: false, minimum: 0.5, maximum: 3.0)),
        ("skipIntroSec", NumberShape(integer: true, minimum: 0, maximum: 600)),
        ("skipOutroSec", NumberShape(integer: true, minimum: 0, maximum: 600)),
        ("skipChapters", ArrayShape(items: StringShape(minLength: 1, maxLength: 200))),
        ("autoDownload", EnumShape(allowed: ["off", "latest", "all"])),
        ("notifyNewEpisodes", BooleanShape()),
    ])
    private static let podcast = ObjectShape(
        required: ["id", "feedUrl", "changedAt"],
        properties: [
            ("id", uuid),
            ("feedUrl", httpURL),
            ("changedAt", timestamp),
            ("subscribedAt", timestamp),
            ("title", text),
            ("author", text),
            ("artworkUrl", httpURL),
            (
                "ids",
                ObjectShape(properties: [
                    ("itunes", NumberShape(integer: true, minimum: 1)),
                    ("podcastIndex", NumberShape(integer: true, minimum: 1)),
                    ("spotify", StringShape("^[0-9A-Za-z]{22}$")),
                ])
            ),
            ("folder", StringShape(minLength: 1, maxLength: 200)),
            ("settings", settings),
        ])
    private static let savedEpisode =
        episodeKey + episodeCache
        + ObjectShape(required: ["changedAt"], properties: [("changedAt", timestamp), ("savedAt", timestamp)])
    private static let episodeProgress =
        episodeKey
        + ObjectShape(
            required: ["changedAt", "positionSec", "played"],
            properties: [
                ("changedAt", timestamp),
                ("positionSec", seconds),
                ("durationSec", seconds),
                ("played", BooleanShape()),
            ])
    private static let historyEntry =
        episodeKey
        + ObjectShape(
            required: ["id", "startedAt", "listenedSec"],
            properties: [
                ("id", uuid),
                ("startedAt", timestamp),
                ("listenedSec", seconds),
                ("completed", BooleanShape()),
                ("device", EnumShape(allowed: ["android", "mac", "ios", "web"])),
            ])
    private static let playlist = ObjectShape(
        required: ["id", "name", "changedAt", "items"],
        properties: [
            ("id", uuid),
            ("name", StringShape(minLength: 1, maxLength: 200)),
            ("changedAt", timestamp),
            ("createdAt", timestamp),
            ("source", StringShape("^[a-z0-9-]+$")),
            ("items", ArrayShape(items: episodeKey + episodeCache)),
        ])

    private static let bookmark =
        episodeKey + episodeCache
        + ObjectShape(
            required: ["id", "positionSec", "changedAt"],
            properties: [
                ("id", uuid),
                ("positionSec", seconds),
                ("note", StringShape(minLength: 1, maxLength: 10_000)),
                ("changedAt", timestamp),
                ("createdAt", timestamp),
            ])

    private static let audioLength = NumberShape(integer: true, minimum: 1)
    private static let place = NumberShape(integer: true, minimum: 0)
    private static let digest =
        episodeKey
        + ObjectShape(
            required: ["changedAt", "audioMs", "chapters", "ads"],
            properties: [
                ("changedAt", timestamp),
                ("audioMs", audioLength),
                ("summary", StringShape(minLength: 1, maxLength: 4_000)),
                ("points", ArrayShape(items: StringShape(minLength: 1, maxLength: 1_000))),
                (
                    "chapters",
                    ArrayShape(
                        items: ObjectShape(
                            required: ["startMs", "title"],
                            properties: [("startMs", place), ("title", StringShape(minLength: 1, maxLength: 200))]))
                ),
                (
                    "ads",
                    ArrayShape(
                        items: ObjectShape(
                            required: ["startMs", "endMs"], properties: [("startMs", place), ("endMs", place)]))
                ),
                ("hasTranscript", BooleanShape()),
            ])
    private static let transcript =
        episodeKey
        + ObjectShape(
            required: ["changedAt", "audioMs", "paragraphs"],
            properties: [
                ("changedAt", timestamp),
                ("audioMs", audioLength),
                (
                    "paragraphs",
                    ArrayShape(
                        items: ObjectShape(
                            required: ["startMs", "text"],
                            properties: [("startMs", place), ("text", StringShape(minLength: 1))]))
                ),
            ])

    private static func file(records: String, record: ObjectShape, removed: ObjectShape?) -> ObjectShape {
        var collections: [(name: String, shape: any Shape)] = [(records, ArrayShape(items: record))]
        if let removed { collections.append(("removed", ArrayShape(items: removed))) }
        return header + ObjectShape(required: collections.map(\.name), properties: collections)
    }

    static func of(_ kind: Kind) -> ObjectShape {
        switch kind {
        case .subscriptions: file(records: "podcasts", record: podcast, removed: idRemoval)
        case .saved: file(records: "episodes", record: savedEpisode, removed: episodeRemoval)
        case .progress: file(records: "episodes", record: episodeProgress, removed: episodeRemoval)
        case .playlists: file(records: "playlists", record: playlist, removed: idRemoval)
        case .bookmarks: file(records: "bookmarks", record: bookmark, removed: idRemoval)
        case .digests: file(records: "digests", record: digest, removed: episodeRemoval)
        case .transcripts: file(records: "episodes", record: transcript, removed: episodeRemoval)
        case .history:
            file(records: "entries", record: historyEntry, removed: nil)
                + ObjectShape(
                    required: ["year"],
                    properties: [("year", NumberShape(integer: true, minimum: 2000, maximum: 9999))])
        }
    }
}
