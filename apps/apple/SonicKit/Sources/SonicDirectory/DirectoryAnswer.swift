import SonicModel
import SonicSync

/// A show a podcast directory knows, with the feed Sonic follows it by.
public struct DirectoryShow: Sendable, Hashable, Identifiable {
    /// The directory's id for the show (iTunes' `collectionId`).
    public let id: Int64
    /// The show's RSS feed: what following it uses.
    public let feedURL: String
    public let title: String?
    public let author: String?
    /// The largest artwork the directory offers.
    public let artworkURL: String?
    /// How many episodes the directory counts (it may lag the feed).
    public let episodeCount: Int64?
    public let genre: String?

    public init(
        id: Int64, feedURL: String, title: String?, author: String? = nil, artworkURL: String? = nil,
        episodeCount: Int64? = nil, genre: String? = nil
    ) {
        self.id = id
        self.feedURL = feedURL
        self.title = title
        self.author = author
        self.artworkURL = artworkURL
        self.episodeCount = episodeCount
        self.genre = genre
    }
}

/// Why a directory's answer could not be read.
public struct DirectoryReadError: Error, Sendable, Equatable, CustomStringConvertible {
    public enum Kind: String, Sendable {
        /// The strict JSON reader refused the bytes (an HTML error page, say).
        case notJSON = "not-json"
        /// JSON, but not the shape of a directory answer.
        case notDirectory = "not-directory"
    }

    public let kind: Kind

    public var description: String { kind.rawValue }
}

/// Reads an iTunes Search API answer, from a search or a lookup, by the rules of
/// `fixtures/directory/README.md` ("The directory"). A port of
/// `discovery.read_directory` in tools/.
public enum DirectoryAnswer {
    /// The largest integer every platform reads exactly from JSON (2^53 − 1).
    static let maxID: Int64 = (1 << 53) - 1

    /// The shows in the answer, in its order. Results without a usable id or web
    /// feed are left out, and so is a repeat of a kept show's id or feed.
    public static func read(_ bytes: [UInt8]) throws(DirectoryReadError) -> [DirectoryShow] {
        let value: JSONValue
        do {
            value = try StrictJSONParser.parse(bytes)
        } catch {
            throw DirectoryReadError(kind: .notJSON)
        }
        guard let object = value.objectValue else { throw DirectoryReadError(kind: .notDirectory) }
        let results: [JSONValue]
        switch object["results"] {
        case nil: results = []
        case .array(let array)?: results = array
        default: throw DirectoryReadError(kind: .notDirectory)
        }

        var shows: [DirectoryShow] = []
        var seenIDs: Set<Int64> = []
        // Feeds compare exactly (scalar by scalar), not by Swift's canonical equivalence.
        var seenFeeds: Set<ExactString> = []
        for raw in results {
            guard let show = show(raw), !seenIDs.contains(show.id),
                !seenFeeds.contains(ExactString(show.feedURL))
            else { continue }
            seenIDs.insert(show.id)
            seenFeeds.insert(ExactString(show.feedURL))
            shows.append(show)
        }
        return shows
    }

    /// One result as a show, or nil when the rules leave it out.
    private static func show(_ raw: JSONValue) -> DirectoryShow? {
        guard let result = raw.objectValue, result.string("kind") == "podcast",
            let id = whole(result["collectionId"], from: 1),
            let feedURL = text(result, "feedUrl"), hasWebScheme(feedURL)
        else { return nil }
        let artwork = ["artworkUrl600", "artworkUrl100", "artworkUrl60", "artworkUrl30"]
            .lazy.compactMap { text(result, $0) }.first(where: hasWebScheme)
        return DirectoryShow(
            id: id, feedURL: feedURL,
            title: text(result, "collectionName") ?? text(result, "trackName"),
            author: text(result, "artistName"),
            artworkURL: artwork,
            episodeCount: whole(result["trackCount"], from: 0),
            genre: text(result, "primaryGenreName"))
    }

    /// A string field, trimmed; missing, empty or of another type gives nil.
    private static func text(_ object: JSONObject, _ key: String) -> String? {
        guard let value = object.string(key)?.trimmingWhitespace, !value.isEmpty else { return nil }
        return value
    }

    /// An integer literal (no fraction, no exponent) from `low` to 2^53 − 1.
    private static func whole(_ value: JSONValue?, from low: Int64) -> Int64? {
        guard case .number(let number)? = value, number.isIntegerLiteral,
            let parsed = Int64(number.literal), (low...maxID).contains(parsed)
        else { return nil }
        return parsed
    }

    /// Starts with `http://` or `https://` (ASCII letters in any case) and has more after it.
    static func hasWebScheme(_ text: String) -> Bool {
        ["http://", "https://"].contains { scheme in
            text.hasPrefixIgnoringASCIICase(scheme) && text.utf8.count > scheme.utf8.count
        }
    }
}
