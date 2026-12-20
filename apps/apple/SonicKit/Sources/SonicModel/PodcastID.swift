import CryptoKit
import Foundation

/// A show's identity on every device (schema/README.md, "Show id").
///
/// The feed's `<podcast:guid>` when it holds a UUID; otherwise the UUIDv5 that
/// the podcast:guid specification derives from the feed URL, so a show keeps
/// its id when its feed moves. Always lowercase.
public struct PodcastID: Hashable, Sendable, CustomStringConvertible {
    public let value: String

    private init(value: String) {
        self.value = value
    }

    public var description: String { value }

    /// The "podcast" namespace of the podcast:guid specification.
    public static let namespace = UUID(uuidString: "ead4c236-bf58-58c6-a2c6-a6b28d128cb6")!

    /// The id for a show with feed `feedURL` and, if the feed has one, the text of
    /// its `<podcast:guid>`. A guid that is not a UUID is ignored.
    public static func of(feedURL: String, feedGuid: String? = nil) -> PodcastID {
        if let guid = feedGuid.map(trimWhitespace), guid.wholeMatch(of: uuidText) != nil {
            return PodcastID(value: guid.lowercased())
        }
        return PodcastID(value: uuid5(namespace: namespace, name: seed(feedURL)))
    }

    /// What the specification hashes: the URL without surrounding whitespace, its
    /// scheme and every trailing `/`. Case, `www.`, ports and queries stay.
    static func seed(_ feedURL: String) -> String {
        var url = trimWhitespace(feedURL)
        if let scheme = url.prefixMatch(of: schemePrefix) {
            url.removeSubrange(scheme.range)
        }
        while url.hasSuffix("/") {
            url.removeLast()
        }
        return url
    }

    /// RFC 9562 UUID version 5: SHA-1 of namespace and name, with version and
    /// variant bits set, written in lowercase.
    static func uuid5(namespace: UUID, name: String) -> String {
        var hasher = Insecure.SHA1()
        withUnsafeBytes(of: namespace.uuid) { hasher.update(bufferPointer: $0) }
        hasher.update(data: Data(name.utf8))
        var bytes = Array(hasher.finalize().prefix(16))
        bytes[6] = (bytes[6] & 0x0F) | 0x50  // version 5
        bytes[8] = (bytes[8] & 0x3F) | 0x80  // RFC 4122 variant
        let hex = bytes.map { byte in
            let digits = String(byte, radix: 16)
            return digits.count == 1 ? "0" + digits : digits
        }
        return [0..<4, 4..<6, 6..<8, 8..<10, 10..<16]
            .map { hex[$0].joined() }
            .joined(separator: "-")
    }

    // Matched scalar by scalar, as Kotlin and Python do.
    private nonisolated(unsafe) static let uuidText =
        #/[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}/#
        .matchingSemantics(.unicodeScalar)
    private nonisolated(unsafe) static let schemePrefix = #/[A-Za-z][A-Za-z0-9+.\-]*:\/\//#
        .matchingSemantics(.unicodeScalar)

    /// Kotlin's `String.trim()`, which the Android app uses: Unicode white space,
    /// including no-break spaces and the information separators U+001C to U+001F.
    private static func trimWhitespace(_ text: String) -> String {
        let scalars = text.unicodeScalars
        guard let start = scalars.firstIndex(where: { !isKotlinWhitespace($0) }) else { return "" }
        let end = scalars.lastIndex(where: { !isKotlinWhitespace($0) })!
        return String(scalars[start...end])
    }

    private static func isKotlinWhitespace(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x09...0x0D, 0x1C...0x1F, 0x20, 0xA0, 0x1680, 0x2000...0x200A, 0x2028, 0x2029, 0x202F, 0x205F, 0x3000:
            true
        default:
            false
        }
    }
}
