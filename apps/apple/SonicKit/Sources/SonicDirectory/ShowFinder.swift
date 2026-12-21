import Foundation
import SonicModel

/// Fetches Spotify show and episode pages, to read the show's name from them.
public protocol SpotifyPages: Sendable {
    /// The page of a Spotify show or episode.
    func page(_ link: SpotifyPage.Link, id: String) async throws(DirectoryError) -> String
}

/// Reads Spotify's public pages over the web, in English, so the description
/// starts with "Podcast" as the rules expect.
public struct WebSpotifyPages: SpotifyPages {
    /// A show page is about 400 KB; far more is not one.
    private static let maxBytes = 4 << 20
    private let web: any WebClient

    public init(web: any WebClient = URLSessionWebClient()) {
        self.web = web
    }

    public func page(_ link: SpotifyPage.Link, id: String) async throws(DirectoryError) -> String {
        let kind = link == .show ? "show" : "episode"
        guard let url = URL(string: "https://open.spotify.com/\(kind)/\(id)") else {
            throw DirectoryError(.failed, "Bad address.")
        }
        let response = try await web.get(
            url, headers: ["Accept-Language": "en", "Accept": "text/html"], maxBytes: Self.maxBytes)
        switch response.status {
        case 200..<300:
            return String(decoding: response.body, as: UTF8.self)
        case 404:
            throw DirectoryError(.failed, "Spotify has no \(kind) at that link.")
        case 429, 503:
            throw DirectoryError(.busy, "Spotify is busy. Try again in a minute.")
        default:
            throw DirectoryError(.failed, "Spotify answered \(response.status).")
        }
    }
}

/// What search found for one input.
public enum SearchOutcome: Sendable, Equatable {
    /// Where a list of shows came from, so the window can say so.
    public enum Origin: Sendable, Equatable {
        /// A search for these words.
        case search(String)
        /// The show an Apple Podcasts link points at.
        case appleLink
        /// A search for the show a Spotify page named.
        case spotify(SpotifyShowName)
    }

    /// Nothing to search for yet (empty, or too short to be worth asking).
    case nothing
    /// Shows to choose from, best first; possibly none.
    case shows([DirectoryShow], Origin)
    /// A feed address, to follow or preview as it is.
    case feed(String)
    /// The input cannot lead to a show; the message says why.
    case unusable(String)
}

/// Turns what the search field holds into shows: asks the directory for words,
/// looks up an Apple Podcasts link's show, reads a Spotify page for the show's
/// name and searches for that, and passes a feed address through.
public struct ShowFinder: Sendable {
    /// Words shorter than this (in characters) are not searched for.
    public static let minimumTerms = 2

    private let directory: any PodcastDirectory
    private let spotify: any SpotifyPages

    public init(directory: any PodcastDirectory = ItunesDirectory(), spotify: any SpotifyPages = WebSpotifyPages()) {
        self.directory = directory
        self.spotify = spotify
    }

    /// What `input` leads to.
    public func find(_ input: SearchInput) async throws(DirectoryError) -> SearchOutcome {
        switch input {
        case .empty:
            return .nothing
        case .terms(let terms):
            guard terms.count >= Self.minimumTerms else { return .nothing }
            return .shows(try await directory.search(terms), .search(terms))
        case .feed(let url):
            return .feed(url)
        case .apple(let id):
            guard let show = try await directory.lookup(id) else {
                return .unusable(
                    "This show has no public feed, so Sonic cannot follow it. Some shows, such as subscription "
                        + "shows, are only on Apple Podcasts.")
            }
            return .shows([show], .appleLink)
        case .spotifyShow(let id):
            return try await spotifyShows(.show, id: id)
        case .spotifyEpisode(let id):
            return try await spotifyShows(.episode, id: id)
        case .unsupported(.apple):
            return .unusable("This Apple Podcasts link is not a show. Copy the link of the show itself.")
        case .unsupported(.spotify):
            return .unusable(
                "Sonic can read links to Spotify shows and episodes. Open this link in a browser and copy "
                    + "the address it ends at.")
        case .unsupported(nil):
            return .unusable("That is not a web address Sonic can read.")
        }
    }

    /// Spotify shares no feeds: read the show's name from its page and search for it.
    private func spotifyShows(_ link: SpotifyPage.Link, id: String) async throws(DirectoryError) -> SearchOutcome {
        let html = try await spotify.page(link, id: id)
        guard let name = SpotifyPage.read(html, link: link) else {
            SonicLog.search.warning("a Spotify \(link.rawValue, privacy: .public) page named no show")
            return .unusable("Spotify’s page did not name the show. Search for it by name instead.")
        }
        return .shows(try await directory.search(name.title), .spotify(name))
    }
}
