import SonicModel

/// What was typed or pasted into the search field: words, a feed address, or a
/// link to a show on Apple Podcasts or Spotify. The rules are
/// `fixtures/directory/README.md` ("Pasted text"); a port of
/// `discovery.classify` in tools/.
public enum SearchInput: Sendable, Hashable {
    /// The services whose links Sonic recognises.
    public enum Service: String, Sendable, Hashable {
        case apple
        case spotify
    }

    /// Nothing but white space.
    case empty
    /// Words to search the directory for, white space collapsed.
    case terms(String)
    /// A web address to follow as a feed, normalised as following does.
    case feed(String)
    /// An Apple Podcasts show, by its directory id.
    case apple(Int64)
    /// A Spotify show, by its id; its page names the show.
    case spotifyShow(String)
    /// A Spotify episode, by its id; its page names its show.
    case spotifyEpisode(String)
    /// A link Sonic cannot use: another page on a known service, or (nil) an
    /// address that is not on the web.
    case unsupported(Service?)

    private static let appleHosts: Set<String> = ["podcasts.apple.com", "itunes.apple.com"]
    private static let spotifyHosts: Set<String> = [
        "open.spotify.com", "play.spotify.com", "spotify.link", "spotify.app.link",
    ]

    /// Reads what the search field was given.
    public static func classify(_ text: String) -> SearchInput {
        let trimmed = text.trimmingWhitespace
        if trimmed.isEmpty { return .empty }
        if trimmed.hasPrefixIgnoringASCIICase("spotify:") { return spotifyURI(trimmed) }
        if isAddress(trimmed) { return address(trimmed) }
        return .terms(trimmed.collapsingWhitespace)
    }

    /// Whether trimmed text is meant as a web address rather than words.
    private static func isAddress(_ text: String) -> Bool {
        text.contains("://") || text.hasPrefixIgnoringASCIICase("feed:")
            || (!text.containsWhitespace && text.contains(".") && text.contains("/"))
    }

    /// `spotify:show:<id>` or `spotify:episode:<id>`.
    private static func spotifyURI(_ text: String) -> SearchInput {
        let parts = text.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 3 else { return .unsupported(.spotify) }
        return spotify(kind: parts[1], id: parts[2])
    }

    /// A web address: a show on Apple Podcasts or Spotify, or a feed to follow.
    private static func address(_ text: String) -> SearchInput {
        guard let url = FeedAddress.normalise(text) else { return .unsupported(nil) }
        let (host, segments) = hostAndPath(url)
        if appleHosts.contains(host) { return apple(segments) }
        if spotifyHosts.contains(host) { return spotifyPath(segments) }
        return .feed(url)
    }

    /// The host in ASCII lower case (no user, port or `www.`) and the path's
    /// non-empty segments. Works on UTF-8 bytes: every delimiter is ASCII, and no
    /// byte of a longer UTF-8 sequence is, so a combining mark after a `/` cannot
    /// hide it as it would in a `Character`.
    static func hostAndPath(_ url: String) -> (host: String, segments: [String]) {
        let bytes = Array(url.utf8)
        let separator: [UInt8] = Array("://".utf8)
        guard
            let start = (0...max(0, bytes.count - separator.count)).first(where: {
                bytes[$0...].starts(with: separator)
            })
        else { return ("", []) }
        let rest = bytes[(start + separator.count)...]
        let authorityEnd = rest.firstIndex(where: { $0 == slash || $0 == question || $0 == hash }) ?? rest.endIndex
        var authority = rest[..<authorityEnd]
        if let at = authority.lastIndex(of: UInt8(ascii: "@")) { authority = authority[(at + 1)...] }
        var host = Array(authority.prefix(while: { $0 != UInt8(ascii: ":") }).map(\.asciiLowercased))
        if host.starts(with: Array("www.".utf8)) { host.removeFirst(4) }
        let path = rest[authorityEnd...].prefix(while: { $0 != question && $0 != hash })
        let segments = path.split(separator: slash).map { String(decoding: $0, as: UTF8.self) }
        return (String(decoding: host, as: UTF8.self), segments)
    }

    private static let slash = UInt8(ascii: "/")
    private static let question = UInt8(ascii: "?")
    private static let hash = UInt8(ascii: "#")

    /// An Apple Podcasts address: the first `id<digits>` segment after a `podcast` segment.
    private static func apple(_ segments: [String]) -> SearchInput {
        guard let podcast = segments.firstIndex(of: "podcast") else { return .unsupported(.apple) }
        for segment in segments[(podcast + 1)...] {
            let bytes = Array(segment.utf8)
            guard bytes.count > 2, bytes.starts(with: Array("id".utf8)),
                bytes.dropFirst(2).allSatisfy({ (0x30...0x39).contains($0) })
            else { continue }
            // Too many digits for Int64 is past 2^53 − 1 too.
            guard let id = Int64(String(decoding: bytes.dropFirst(2), as: UTF8.self)),
                (1...DirectoryAnswer.maxID).contains(id)
            else { break }
            return .apple(id)
        }
        return .unsupported(.apple)
    }

    /// A Spotify address: `[embed/][intl-xx/](show|episode)/<id>`.
    private static func spotifyPath(_ segments: [String]) -> SearchInput {
        let rest = segments.drop(while: { $0 == "embed" || $0.utf8.starts(with: "intl-".utf8) })
        guard rest.count >= 2 else { return .unsupported(.spotify) }
        return spotify(kind: Substring(rest[rest.startIndex]), id: Substring(rest[rest.startIndex + 1]))
    }

    private static func spotify(kind: Substring, id: Substring) -> SearchInput {
        let isID = id.utf8.count == 22 && id.utf8.allSatisfy { $0.isASCIILetterOrDigit }
        guard isID else { return .unsupported(.spotify) }
        switch kind {
        case "show": return .spotifyShow(String(id))
        case "episode": return .spotifyEpisode(String(id))
        default: return .unsupported(.spotify)
        }
    }
}

extension UInt8 {
    fileprivate var isASCIILetterOrDigit: Bool {
        (0x30...0x39).contains(self) || (0x41...0x5A).contains(self) || (0x61...0x7A).contains(self)
    }
}
