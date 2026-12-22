import SonicModel
import SonicSync

/// Why a page of the library could not be read.
struct LibraryPageError: Error, Equatable {
    enum Kind: String, Sendable {
        /// The strict JSON reader refused the bytes (an HTML error page, say).
        case notJSON = "not-json"
        /// JSON, but not the shape of a page, or its next page is not on Spotify's API.
        case notPage = "not-page"
    }

    let kind: Kind
}

/// One page of the owner's Spotify library, read by the rules of
/// `fixtures/spotify-import/README.md` ("The library's pages"). A port of
/// `spotify.read_library_page` in tools/.
struct LibraryPage<Item: Identifiable & Sendable>: Sendable where Item.ID == String {
    let items: [Item]
    /// The next page's address; nil on the last.
    let next: String?

    fileprivate init(_ bytes: [UInt8], field: String, read: (JSONObject) -> Item?) throws(LibraryPageError) {
        let value: JSONValue
        do {
            value = try StrictJSONParser.parse(bytes)
        } catch {
            throw LibraryPageError(kind: .notJSON)
        }
        guard let page = value.objectValue, let raw = page.array("items") else {
            throw LibraryPageError(kind: .notPage)
        }
        switch page["next"] {
        case nil, .null: next = nil
        // The next request carries the owner's token: it goes to Spotify's API or nowhere.
        case .string(let address) where address.utf8.starts(with: SpotifyAPI.base.utf8): next = address
        default: throw LibraryPageError(kind: .notPage)
        }
        var seen: Set<ExactString> = []
        items = raw.compactMap { entry in
            guard let item = entry.objectValue?[field]?.objectValue.flatMap(read),
                seen.insert(ExactString(item.id)).inserted
            else { return nil }
            return item
        }
    }
}

extension LibraryPage where Item == SpotifyShow {
    /// A page of `/me/shows`: the shows the owner follows.
    init(shows bytes: [UInt8]) throws(LibraryPageError) {
        try self.init(bytes, field: "show", read: SpotifyShow.init)
    }
}

extension LibraryPage where Item == SpotifyEpisode {
    /// A page of `/me/episodes`: the episodes the owner saved.
    init(episodes bytes: [UInt8]) throws(LibraryPageError) {
        try self.init(bytes, field: "episode", read: SpotifyEpisode.init)
    }
}

/// Spotify's Web API.
enum SpotifyAPI {
    static let base = "https://api.spotify.com/v1/"
}

extension SpotifyShow {
    fileprivate init?(_ raw: JSONObject) {
        guard let id = raw.string("id"), !id.isEmpty else { return nil }
        self.init(id: id, name: raw.text("name") ?? "", publisher: raw.text("publisher"), url: raw.pageURL)
    }
}

extension SpotifyEpisode {
    fileprivate init?(_ raw: JSONObject) {
        // Without its show there is nothing to look for.
        guard let id = raw.string("id"), !id.isEmpty, let show = raw["show"]?.objectValue.flatMap(SpotifyShow.init)
        else { return nil }
        self.init(id: id, name: raw.text("name") ?? "", releaseDate: raw.releaseDay, show: show, url: raw.pageURL)
    }
}

extension JSONObject {
    /// A string field, trimmed; missing, empty or of another type gives nil.
    fileprivate func text(_ key: String) -> String? {
        guard let value = string(key)?.trimmingWhitespace, !value.isEmpty else { return nil }
        return value
    }

    /// The address of a show's or an episode's own page on Spotify.
    fileprivate var pageURL: String? {
        guard let url = self["external_urls"]?.objectValue?.text("spotify"), url.utf8.starts(with: "https://".utf8)
        else { return nil }
        return url
    }

    /// The release date, only when it is a day that exists, written `YYYY-MM-DD`.
    fileprivate var releaseDay: Instant? {
        if let precision = self["release_date_precision"], precision != .string("day") { return nil }
        guard let bytes = string("release_date").map({ Array($0.utf8) }), bytes.count == 10,
            bytes[4] == UInt8(ascii: "-"), bytes[7] == UInt8(ascii: "-")
        else { return nil }
        func number(_ range: Range<Int>) -> Int? {
            bytes[range].reduce(0 as Int?) { total, byte in
                guard let total, (0x30...0x39).contains(byte) else { return nil }
                return total * 10 + Int(byte - 0x30)
            }
        }
        guard let year = number(0..<4), let month = number(5..<7), let day = number(8..<10) else { return nil }
        return Instant(year: year, month: month, day: day)
    }
}
