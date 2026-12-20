import SonicModel

/// A JSON value as the Drive contract reads it (schema/README.md).
///
/// Equality is the contract's, not Swift's: strings and keys compare by their
/// Unicode scalars (never by canonical equivalence), objects ignore member
/// order, and numbers are equal when every platform reads the same value.
public enum JSONValue: Sendable, Hashable {
    case null
    case bool(Bool)
    case number(JSONNumber)
    case string(String)
    case array([JSONValue])
    case object(JSONObject)

    public static func == (lhs: JSONValue, rhs: JSONValue) -> Bool {
        switch (lhs, rhs) {
        case (.null, .null): true
        case (.bool(let a), .bool(let b)): a == b
        case (.number(let a), .number(let b)): a == b
        case (.string(let a), .string(let b)): a.exactlyEquals(b)
        case (.array(let a), .array(let b)): a == b
        case (.object(let a), .object(let b)): a == b
        default: false
        }
    }

    public func hash(into hasher: inout Hasher) {
        switch self {
        case .null: hasher.combine(0)
        case .bool(let value): hasher.combine(value)
        case .number(let value): hasher.combine(value)
        case .string(let value): hasher.combine(ExactString(value))
        case .array(let values): hasher.combine(values)
        case .object(let value): hasher.combine(value)
        }
    }

    public var objectValue: JSONObject? {
        if case .object(let object) = self { object } else { nil }
    }

    public var stringValue: String? {
        if case .string(let text) = self { text } else { nil }
    }

    public var arrayValue: [JSONValue]? {
        if case .array(let items) = self { items } else { nil }
    }

    public var numberValue: JSONNumber? {
        if case .number(let number) = self { number } else { nil }
    }

    public var boolValue: Bool? {
        if case .bool(let value) = self { value } else { nil }
    }

    /// `.string(text)`, or `.null` for nil: how optional fields are written.
    public static func string(orNull text: String?) -> JSONValue {
        text.map(JSONValue.string) ?? .null
    }
}

/// A JSON object that keeps its members in the order read; the canonical
/// writer sorts them. Keys are exact: "é" and "e" + U+0301 are two keys.
public struct JSONObject: Sendable, Hashable {
    /// Keys in insertion order.
    public private(set) var keys: [String] = []
    private var storage: [ExactString: JSONValue] = [:]

    public init() {}

    /// Members in order; a repeated key keeps its first position and its last value.
    public init(_ members: [(String, JSONValue)]) {
        for (name, value) in members {
            self[name] = value
        }
    }

    public var isEmpty: Bool { keys.isEmpty }
    public var count: Int { keys.count }

    /// The members in insertion order.
    public var members: [(name: String, value: JSONValue)] {
        keys.map { ($0, storage[ExactString($0)]!) }
    }

    public func contains(_ name: String) -> Bool {
        storage[ExactString(name)] != nil
    }

    /// Reads, sets or (with nil) removes a member. A new member goes last.
    public subscript(name: String) -> JSONValue? {
        get { storage[ExactString(name)] }
        set {
            let key = ExactString(name)
            switch (storage[key], newValue) {
            case (nil, let value?):
                keys.append(name)
                storage[key] = value
            case (_?, let value?):
                storage[key] = value
            case (_?, nil):
                storage[key] = nil
                keys.removeAll { $0.exactlyEquals(name) }
            case (nil, nil):
                break
            }
        }
    }

    /// The member as a string, or nil if it is absent or not a string.
    public func string(_ name: String) -> String? { self[name]?.stringValue }

    /// The member as an array, or nil if it is absent or not an array.
    public func array(_ name: String) -> [JSONValue]? { self[name]?.arrayValue }

    public func with(_ name: String, _ value: JSONValue) -> JSONObject {
        var copy = self
        copy[name] = value
        return copy
    }

    public func without(_ names: [String]) -> JSONObject {
        var copy = self
        for name in names {
            copy[name] = nil
        }
        return copy
    }

    // Order does not matter, as for any JSON object.
    public static func == (lhs: JSONObject, rhs: JSONObject) -> Bool {
        lhs.storage == rhs.storage
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(storage)
    }
}
