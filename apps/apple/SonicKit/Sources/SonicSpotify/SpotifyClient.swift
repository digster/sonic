import Foundation
import SonicModel
import SonicSync

/// The owner's Spotify library, read only. A protocol, so the import's tests
/// hand it a library of their own.
public protocol SpotifyLibrary: Sendable {
    /// The shows the owner follows, in Spotify's order. `found` hears how many so far.
    func followedShows(found: @escaping @Sendable (Int) async -> Void) async throws -> [SpotifyShow]
    /// The episodes the owner saved, most recently saved first.
    func savedEpisodes(found: @escaping @Sendable (Int) async -> Void) async throws -> [SpotifyEpisode]
}

/// `SpotifyLibrary` over Spotify's Web API, with a token from `SpotifySignIn`.
///
/// A busy Spotify (429, 5xx) is asked again after the wait it names, as long as
/// that is short enough to sit through.
public struct SpotifyClient: SpotifyLibrary {
    /// The most Spotify gives at once.
    private static let pageSize = 50
    private static let attempts = 5
    /// A longer wait is the owner's to decide: Spotify's quotas can ask for hours.
    private static let longestWaitSeconds = 60
    /// More pages than any library has: the end of a list that never ends.
    private static let maxPages = 1000

    private let http: SpotifyHTTP
    private let token: String
    private let sleep: @Sendable (Duration) async throws -> Void

    public init(token: String) {
        self.init(token: token, configuration: SpotifyHTTP.defaultConfiguration()) { try await Task.sleep(for: $0) }
    }

    /// `configuration` and `sleep` are for tests.
    init(
        token: String, configuration: URLSessionConfiguration,
        sleep: @escaping @Sendable (Duration) async throws -> Void
    ) {
        http = SpotifyHTTP(configuration: configuration)
        self.token = token
        self.sleep = sleep
    }

    public func followedShows(found: @escaping @Sendable (Int) async -> Void) async throws -> [SpotifyShow] {
        try await all("me/shows", found: found) { bytes throws(LibraryPageError) in
            try LibraryPage<SpotifyShow>(shows: bytes)
        }
    }

    public func savedEpisodes(found: @escaping @Sendable (Int) async -> Void) async throws -> [SpotifyEpisode] {
        try await all("me/episodes", found: found) { bytes throws(LibraryPageError) in
            try LibraryPage<SpotifyEpisode>(episodes: bytes)
        }
    }

    /// Every item of a list, page after page, each id once: one saved while the
    /// pages are read moves the rest along, and the last of a page comes again.
    private func all<Item>(
        _ path: String, found: @Sendable (Int) async -> Void,
        read: ([UInt8]) throws(LibraryPageError) -> LibraryPage<Item>
    ) async throws -> [Item] {
        var items: [Item] = []
        var seen: Set<ExactString> = []
        var next: String? = "\(SpotifyAPI.base)\(path)?limit=\(Self.pageSize)&offset=0"
        for _ in 0..<Self.maxPages {
            guard let address = next else { break }
            let page: LibraryPage<Item>
            do {
                page = try read(try await get(address))
            } catch let error as LibraryPageError {
                SonicLog.spotify.error(
                    "\(path, privacy: .public) could not be read (\(error.kind.rawValue, privacy: .public))")
                throw SpotifyError(.unreadable, "Spotify’s answer could not be read.")
            }
            items += page.items.filter { seen.insert(ExactString($0.id)).inserted }
            await found(items.count)
            next = page.next
        }
        SonicLog.spotify.info("\(path, privacy: .public): \(items.count) items")
        return items
    }

    private func get(_ address: String) async throws -> [UInt8] {
        guard let url = URL(string: address) else {
            throw SpotifyError(.unreadable, "Spotify’s answer could not be read.")
        }
        var request = URLRequest(url: url)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        for attempt in 1...Self.attempts {
            let answer = try await http.send(request)
            switch answer.status {
            case 200: return answer.body
            case 401: throw SpotifyError(.signIn, "The Spotify sign-in has ended. Sign in again.")
            case 403:
                throw SpotifyError(
                    .refused,
                    "Spotify refused access to your library. The Spotify app’s owner needs Spotify Premium, and another account has to be added under User Management in the app’s settings."
                )
            case 429, 500...:
                let wait = answer.retryAfterSeconds ?? 1 << attempt
                SonicLog.spotify.warning("Spotify answered \(answer.status); it asks to wait \(wait) s")
                guard attempt < Self.attempts, wait <= Self.longestWaitSeconds else { throw Self.busy(answer) }
                try await sleep(.seconds(max(0, wait)))
            default:
                throw SpotifyError(.failed, "Spotify answered \(answer.status).")
            }
        }
        throw SpotifyError(.busy, "Spotify is busy. Try again in a few minutes.")
    }

    private static func busy(_ answer: SpotifyAnswer) -> SpotifyError {
        guard let wait = answer.retryAfterSeconds, wait > longestWaitSeconds else {
            return SpotifyError(.busy, "Spotify is busy. Try again in a few minutes.")
        }
        let time = Duration.seconds(wait).formatted(.units(allowed: [.hours, .minutes], width: .wide))
        return SpotifyError(.busy, "Spotify wants no more requests for \(time). Try again after that.")
    }
}
