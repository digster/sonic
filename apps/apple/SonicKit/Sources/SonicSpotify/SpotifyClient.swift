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

/// Where the client's access tokens come from: `SpotifySignIn`'s one, or `SpotifyAccess`.
protocol SpotifyTokens: Sendable {
    func token() async throws -> String
    /// Spotify did not take `token`: the next one asked for has to be another, if there is one.
    func refused(_ token: String) async
}

/// The one token of an import.
private struct OneToken: SpotifyTokens {
    let value: String
    func token() -> String { value }
    func refused(_ token: String) {}
}

/// Spotify's Web API: the owner's library (`SpotifyLibrary`), and saving to it (`SpotifySaving`).
///
/// A busy Spotify (429, 5xx) is asked again after the wait it names, as long as
/// that is short enough to sit through. One whose quota is spent is left alone.
public struct SpotifyClient: SpotifyLibrary {
    /// The most Spotify gives at once.
    private static let pageSize = 50
    private static let attempts = 5
    /// A longer wait is the owner's to decide: Spotify's quotas can ask for hours.
    private static let longestWaitSeconds = 60
    /// More pages than any library has: the end of a list that never ends.
    private static let maxPages = 1000

    private let http: SpotifyHTTP
    private let tokens: any SpotifyTokens
    private let sleep: @Sendable (Duration) async throws -> Void

    public init(token: String) {
        self.init(tokens: OneToken(value: token))
    }

    init(tokens: any SpotifyTokens) {
        self.init(tokens: tokens, configuration: SpotifyHTTP.defaultConfiguration()) { try await Task.sleep(for: $0) }
    }

    /// `configuration` and `sleep` are for tests.
    init(
        token: String, configuration: URLSessionConfiguration,
        sleep: @escaping @Sendable (Duration) async throws -> Void
    ) {
        self.init(tokens: OneToken(value: token), configuration: configuration, sleep: sleep)
    }

    init(
        tokens: any SpotifyTokens, configuration: URLSessionConfiguration,
        sleep: @escaping @Sendable (Duration) async throws -> Void
    ) {
        http = SpotifyHTTP(configuration: configuration)
        self.tokens = tokens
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
        guard let body = try await getIfThere(address) else {
            throw SpotifyError(.failed, "Spotify answered 404.")
        }
        return body
    }

    /// Nil when Spotify has nothing at `address` (404).
    func getIfThere(_ address: String) async throws -> [UInt8]? {
        let answer = try await send("GET", address)
        return answer.status == 404 ? nil : answer.body
    }

    /// Sends a request, waiting out a busy Spotify and renewing a token it refuses, once.
    /// Returns an answer that worked, or that nothing is there; throws for any other.
    func send(_ method: String, _ address: String) async throws -> SpotifyAnswer {
        guard let url = URL(string: address) else {
            throw SpotifyError(.unreadable, "Spotify’s answer could not be read.")
        }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        var token = try await tokens.token()
        var isRenewed = false
        var attempt = 1
        while true {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            let answer = try await http.send(request)
            switch answer.status {
            case 200..<300, 404: return answer
            case 401:
                await tokens.refused(token)
                let next = isRenewed ? token : try await tokens.token()
                guard next != token else {
                    throw SpotifyError(.signIn, "The Spotify sign-in has ended. Sign in again.")
                }
                (token, isRenewed) = (next, true)
            case 403:
                throw SpotifyError(
                    .refused,
                    "Spotify refused access to your library. The Spotify app’s owner needs Spotify Premium, and another account has to be added under User Management in the app’s settings."
                )
            case 429, 500...:
                let wait = answer.retryAfterSeconds ?? 1 << attempt
                SonicLog.spotify.warning("Spotify answered \(answer.status); it asks to wait \(wait) s")
                guard attempt < Self.attempts, wait <= Self.longestWaitSeconds, !answer.isOverQuota else {
                    throw Self.busy(answer)
                }
                attempt += 1
                try await sleep(.seconds(max(0, wait)))
            default:
                throw SpotifyError(.failed, "Spotify answered \(answer.status).")
            }
        }
    }

    private static func busy(_ answer: SpotifyAnswer) -> SpotifyError {
        guard let wait = answer.retryAfterSeconds, wait > longestWaitSeconds else {
            return SpotifyError(
                .busy, "Spotify is busy. Try again in a few minutes.", retryAfterSeconds: answer.retryAfterSeconds)
        }
        let time = Duration.seconds(wait).formatted(.units(allowed: [.hours, .minutes], width: .wide))
        return SpotifyError(
            .busy, "Spotify wants no more requests for \(time). Try again after that.", retryAfterSeconds: wait)
    }
}

extension SpotifyAnswer {
    /// The app's quota is spent, which asking again only makes worse, however short the wait it names.
    fileprivate var isOverQuota: Bool {
        let error = (try? StrictJSONParser.parse(body))?.objectValue?["error"]?.objectValue
        return status == 429 && error?.string("reason") == "QUOTA_EXCEEDED"
    }
}
