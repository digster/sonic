import SonicModel

/// The show a Spotify page names, read from its link-preview tags.
public struct SpotifyShowName: Sendable, Hashable {
    public let title: String
    /// Only a show's own page names its publisher.
    public let publisher: String?

    public init(title: String, publisher: String?) {
        self.title = title
        self.publisher = publisher
    }
}

/// Reads a Spotify show or episode page by the rules of
/// `fixtures/directory/README.md` ("Spotify pages"); a port of
/// `discovery.read_spotify_page` in tools/.
///
/// Spotify shares no feed addresses and its API needs a signed-in account, but
/// every show and episode has a public page whose `og:` tags name the show.
/// (Its oEmbed endpoint gives a show's latest episode title, so it is no use.)
public enum SpotifyPage {
    /// The kind of link a page was fetched for.
    public enum Link: String, Sendable {
        case show = "spotify-show"
        case episode = "spotify-episode"
    }

    /// The show the page names, or nil when it names none.
    public static func read(_ html: String, link: Link) -> SpotifyShowName? {
        let meta = metaContent(Array(html.utf8))
        // Split on scalars: as a Character, a middle dot with a combining mark after it is not one.
        let parts = (meta["og:description"] ?? "").unicodeScalars
            .split(separator: "\u{B7}", omittingEmptySubsequences: false)
            .map { String(String.UnicodeScalarView($0)).trimmingWhitespace }
        let title: String?
        var publisher: String?
        switch link {
        case .episode:
            title = parts.count >= 2 ? parts.dropLast().joined(separator: " \u{B7} ") : nil
        case .show:
            title = meta["og:title"]
            if parts.count >= 2, parts[0] == "Podcast", !parts[1].isEmpty { publisher = parts[1] }
        }
        guard let title, !title.isEmpty else { return nil }
        return SpotifyShowName(title: title, publisher: publisher)
    }

    // MARK: - Tags

    /// The first `content` for each key (`property`, else `name`), decoded and collapsed.
    ///
    /// Works on UTF-8 bytes: the tag syntax is all ASCII, and no byte of a longer
    /// UTF-8 sequence is ASCII, so the scan cannot split a character.
    static func metaContent(_ bytes: [UInt8]) -> [String: String] {
        var found: [String: String] = [:]
        var index = 0
        // The next search starts right after `<meta`, not after the tag: a
        // `<meta` inside an attribute value counts too, as in the reference.
        while let start = nextMetaTag(in: bytes, from: index) {
            let attributes = attributesOfTag(bytes, from: start)
            index = start
            guard let key = attributes["property"] ?? attributes["name"], let content = attributes["content"],
                found[key] == nil
            else { continue }
            found[key] = decodeReferences(content).collapsingWhitespace
        }
        return found
    }

    private static let htmlSpace: Set<UInt8> = [0x20, 0x09, 0x0A, 0x0C, 0x0D]
    private static let slash = UInt8(ascii: "/")
    private static let close = UInt8(ascii: ">")
    private static let equals = UInt8(ascii: "=")

    /// Where the attributes of the next `<meta` tag (any case, followed by white
    /// space, `/` or `>`) start, or nil when there is none.
    private static func nextMetaTag(in bytes: [UInt8], from start: Int) -> Int? {
        let name = Array("<meta".utf8)
        var index = start
        while let open = bytes[index...].firstIndex(of: UInt8(ascii: "<")), open + name.count < bytes.count {
            let after = open + name.count
            let matches = zip(bytes[open..<after], name).allSatisfy { $0.asciiLowercased == $1 }
            if matches, htmlSpace.contains(bytes[after]) || bytes[after] == slash || bytes[after] == close {
                return after
            }
            index = open + 1
        }
        return nil
    }

    /// A tag's attributes: names in ASCII lower case, the first value of a
    /// repeated name kept. The tag ends at the first `>` outside a value.
    private static func attributesOfTag(_ bytes: [UInt8], from start: Int) -> [String: String] {
        var attributes: [String: String] = [:]
        var i = start
        let n = bytes.count
        while i < n {
            let byte = bytes[i]
            if htmlSpace.contains(byte) || byte == slash {
                i += 1
                continue
            }
            if byte == close { break }
            let nameStart = i
            while i < n, !htmlSpace.contains(bytes[i]), ![slash, close, equals].contains(bytes[i]) { i += 1 }
            let name = String(decoding: bytes[nameStart..<i].map(\.asciiLowercased), as: UTF8.self)
            var j = i
            while j < n, htmlSpace.contains(bytes[j]) { j += 1 }
            var value: ArraySlice<UInt8> = []
            if j < n, bytes[j] == equals {
                j += 1
                while j < n, htmlSpace.contains(bytes[j]) { j += 1 }
                if j < n, bytes[j] == UInt8(ascii: "\"") || bytes[j] == UInt8(ascii: "'") {
                    let quote = bytes[j]
                    let closing = bytes[(j + 1)...].firstIndex(of: quote) ?? n
                    value = bytes[(j + 1)..<closing]
                    i = min(closing + 1, n)
                } else {
                    let valueStart = j
                    while j < n, !htmlSpace.contains(bytes[j]), bytes[j] != close { j += 1 }
                    value = bytes[valueStart..<j]
                    i = j
                }
            }
            if attributes[name] == nil { attributes[name] = String(decoding: value, as: UTF8.self) }
        }
        return attributes
    }

    // MARK: - Character references

    private static let named: [String: String] = [
        "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": "\u{A0}",
    ]

    /// Decodes `&#NN;`, `&#xHH;` and the six named references; anything else,
    /// and a reference not closed by `;`, stays as written.
    static func decodeReferences(_ text: String) -> String {
        guard text.contains("&") else { return text }
        var result = String.UnicodeScalarView()
        let scalars = Array(text.unicodeScalars)
        var i = 0
        while i < scalars.count {
            if scalars[i] == "&", let (decoded, next) = reference(in: scalars, at: i) {
                result.append(contentsOf: decoded.unicodeScalars)
                i = next
            } else {
                result.append(scalars[i])
                i += 1
            }
        }
        return String(result)
    }

    /// The reference starting at the `&` at `start`, and where it ends. A body is
    /// only ASCII letters, digits and `#`, so the scan for `;` stops at anything else.
    private static func reference(in scalars: [Unicode.Scalar], at start: Int) -> (String, Int)? {
        var semicolon = start + 1
        while semicolon < scalars.count,
            scalars[semicolon].isASCIILetter || scalars[semicolon].isASCIIDigit
                || scalars[semicolon] == "#"
        {
            semicolon += 1
        }
        guard semicolon < scalars.count, scalars[semicolon] == ";", semicolon > start + 1 else { return nil }
        let body = scalars[(start + 1)..<semicolon]
        if body.first == "#" {
            let isHex = body.count > 1 && (body[body.startIndex + 1] == "x" || body[body.startIndex + 1] == "X")
            let digits = body.dropFirst(isHex ? 2 : 1)
            let valid = isHex ? digits.allSatisfy(\.isASCIIHexDigit) : digits.allSatisfy(\.isASCIIDigit)
            guard !digits.isEmpty, valid else { return nil }
            // Past U+10FFFF (or too long to hold) reads as the replacement character.
            let value = UInt32(String(String.UnicodeScalarView(digits)), radix: isHex ? 16 : 10)
            guard let value, value != 0, let scalar = Unicode.Scalar(value) else { return ("\u{FFFD}", semicolon + 1) }
            return (String(scalar), semicolon + 1)
        }
        guard body.allSatisfy(\.isASCIILetter), let decoded = named[String(String.UnicodeScalarView(body))] else {
            return nil
        }
        return (decoded, semicolon + 1)
    }
}

extension Unicode.Scalar {
    fileprivate var isASCIIDigit: Bool { ("0"..."9").contains(self) }
    fileprivate var isASCIIHexDigit: Bool { isASCIIDigit || ("a"..."f").contains(self) || ("A"..."F").contains(self) }
    fileprivate var isASCIILetter: Bool { ("a"..."z").contains(self) || ("A"..."Z").contains(self) }
}
