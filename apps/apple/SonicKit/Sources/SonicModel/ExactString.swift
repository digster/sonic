/// A string compared by its Unicode scalars, never by canonical equivalence.
///
/// Swift's `String` compares and hashes by canonical equivalence: a
/// precomposed "é" (U+00E9) equals "e" followed by U+0301, and a `Set<String>`
/// or `[String: …]` treats them as one key. The Drive contract and the feed
/// rules compare text exactly and order it by code point, which is the order
/// of the UTF-8 bytes (schema/README.md, "Traps for implementers"). Wrap a
/// string in `ExactString` wherever it is a key, compared or sorted.
public struct ExactString: Hashable, Comparable, Sendable, CustomStringConvertible {
    public let value: String

    public init(_ value: String) {
        self.value = value
    }

    public var description: String { value }

    public static func == (lhs: ExactString, rhs: ExactString) -> Bool {
        lhs.value.utf8.elementsEqual(rhs.value.utf8)
    }

    public func hash(into hasher: inout Hasher) {
        for byte in value.utf8 {
            hasher.combine(byte)
        }
        hasher.combine(value.utf8.count)
    }

    /// Code point order: comparing UTF-8 bytes, unsigned, gives the same result.
    public static func < (lhs: ExactString, rhs: ExactString) -> Bool {
        lhs.value.utf8.lexicographicallyPrecedes(rhs.value.utf8)
    }
}

extension String {
    /// True when the two strings hold the same Unicode scalars (no canonical equivalence).
    public func exactlyEquals(_ other: String) -> Bool {
        utf8.elementsEqual(other.utf8)
    }

    /// Code point (UTF-8 byte) order: `-1`, `0` or `1`.
    public func codePointCompare(_ other: String) -> Int {
        var left = utf8.makeIterator()
        var right = other.utf8.makeIterator()
        while true {
            switch (left.next(), right.next()) {
            case (nil, nil): return 0
            case (nil, _): return -1
            case (_, nil): return 1
            case (let a?, let b?) where a != b: return a < b ? -1 : 1
            default: continue
            }
        }
    }
}
