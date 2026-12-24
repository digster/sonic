import Foundation
import SonicLibrary
import SonicModel
import SonicSignIn
import SonicSync

/// An episode as Spotify's search and a show's list name it: without its show.
struct ListedEpisode: Sendable, Equatable {
    let id: String
    let name: String
    /// The start of its release day in UTC; nil when Spotify gives only a month or a year.
    let releaseDate: Instant?
}

/// Finding the library's episodes on Spotify and saving them to the owner's library there
/// ("Your Episodes"). A wrong match is worse than none, so it goes by the import's rules
/// (`Matching`), the other way round.
///
/// Every request counts towards a quota that Spotify does not publish: one episode takes
/// two when its search finds it, five at most.
extension SpotifyClient {
    /// The most Spotify saves at once.
    static let savedAtOnce = 40
    /// The most a search gives (since February 2026) and a list.
    private static let searchLimit = 10
    private static let listLimit = 50
    /// Longer queries are refused.
    private static let longestQuery = 250

    /// The id of an episode of the library on Spotify, or nil when it is not there.
    func find(_ save: UnsentSave) async throws -> String? {
        guard let title = save.title, let showTitle = save.showTitle else { return nil }
        // One search finds an episode of any age by its own title and its show's.
        let found = try await search("\(title) \(showTitle)", for: "episode").compactMap(ListedEpisode.init)
        for episode in Matching.ranked(found, title: title, publishedAt: save.publishedAt).prefix(2) {
            // It does not say of which show each is, and a title such as "Trailer" is in many.
            if let whole = try await self.episode(episode.id), Matching.isShow(whole.show, named: showTitle) {
                return whole.id
            }
        }
        // One that has just come out may not be in the search yet. It is in its show's list,
        // which starts with the newest.
        let shows = try await search(showTitle, for: "show").compactMap(SpotifyShow.init)
        for show in shows.filter({ Matching.isShow($0, named: showTitle) }).prefix(2) {
            let newest = try await newestEpisodes(ofShow: show.id)
            if let episode = Matching.ranked(newest, title: title, publishedAt: save.publishedAt).first {
                return episode.id
            }
        }
        return nil
    }

    /// Saves episodes, `savedAtOnce` at most, to the owner's library. One that is there stays.
    func save(_ ids: [String]) async throws {
        let answer = try await send(
            "PUT",
            "\(SpotifyAPI.base)me/library?"
                + query(("uris", ids.map { "spotify:episode:\($0)" }.joined(separator: ","))))
        guard answer.status != 404 else { throw SpotifyError(.failed, "Spotify answered 404.") }
        SonicLog.spotify.info("saved \(ids.count) episodes on Spotify")
    }

    // MARK: - Asking

    private func search(_ words: String, for type: String) async throws -> [JSONObject] {
        // A colon would make a filter of the word before it ("Year: …"), and quotes ask for an exact phrase.
        let plain = words.map { $0 == ":" || $0 == "\"" ? " " : $0 }
        let address =
            "\(SpotifyAPI.base)search?"
            + query(
                ("q", String(plain.prefix(Self.longestQuery))), ("type", type), ("limit", String(Self.searchLimit)))
        return try await items(at: address) { $0["\(type)s"]?.objectValue }
    }

    private func newestEpisodes(ofShow id: String) async throws -> [ListedEpisode] {
        try await items(at: "\(SpotifyAPI.base)shows/\(id)/episodes?" + query(("limit", String(Self.listLimit)))) { $0 }
            .compactMap(ListedEpisode.init)
    }

    /// Nil when Spotify does not have it, or not in the owner's country.
    private func episode(_ id: String) async throws -> SpotifyEpisode? {
        try await object(at: "\(SpotifyAPI.base)episodes/\(id)").flatMap(SpotifyEpisode.init)
    }

    /// The items of a page, which is `page` of the answer. Spotify sends `null` for some.
    private func items(at address: String, page: (JSONObject) -> JSONObject?) async throws -> [JSONObject] {
        guard let answer = try await object(at: address) else { return [] }
        guard let items = page(answer)?.array("items") else { throw Self.unreadable }
        return items.compactMap(\.objectValue)
    }

    private func object(at address: String) async throws -> JSONObject? {
        guard let body = try await getIfThere(address) else { return nil }
        guard let object = (try? StrictJSONParser.parse(body))?.objectValue else { throw Self.unreadable }
        return object
    }

    private func query(_ fields: (String, String)...) -> String { FormEncoding.encode(fields) }

    private static let unreadable = SpotifyError(.unreadable, "Spotify’s answer could not be read.")
}

extension ListedEpisode {
    init?(_ raw: JSONObject) {
        guard let id = raw.string("id"), !id.isEmpty else { return nil }
        self.init(id: id, name: raw.text("name") ?? "", releaseDate: raw.releaseDay)
    }
}
