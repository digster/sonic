import Foundation
import SonicModel

/// A podcast directory: finds shows by name, and looks one up by its id.
public protocol PodcastDirectory: Sendable {
    /// Shows matching `terms`, best first.
    func search(_ terms: String) async throws(DirectoryError) -> [DirectoryShow]
    /// The show with directory id `id`, or nil when it has none or no public feed.
    func lookup(_ id: Int64) async throws(DirectoryError) -> DirectoryShow?
}

/// Requests allowed in a sliding window: Apple asks iTunes Search API clients
/// to stay near 20 requests a minute. `reserve` says how long a request must
/// wait; it records the request at the moment it will be sent.
///
/// Times are durations since a fixed start, so the window is a pure value that
/// tests drive with any times they like.
struct RateWindow: Sendable {
    let limit: Int
    let period: Duration
    /// When the requests still inside the window were (or will be) sent, in order.
    private(set) var sent: [Duration] = []

    init(limit: Int, per period: Duration) {
        precondition(limit > 0)
        self.limit = limit
        self.period = period
    }

    /// Apple's guidance for the iTunes Search API.
    static let apple = RateWindow(limit: 20, per: .seconds(60))

    /// Reserves the next request at or after `now`; returns how long to wait.
    mutating func reserve(at now: Duration) -> Duration {
        sent.removeAll { $0 <= now - period }
        // With `limit` requests in the window, the next may go once the oldest
        // of the last `limit` leaves it.
        let at = sent.count < limit ? now : max(now, sent[sent.count - limit] + period)
        sent.append(at)
        return at - now
    }

    /// Gives back a reservation that was never used (its wait was cancelled).
    mutating func release(_ at: Duration) {
        if let index = sent.lastIndex(of: at) { sent.remove(at: index) }
    }
}

/// The iTunes Search API, which needs no key: search by name, lookup by id.
///
/// Answers are read by `DirectoryAnswer` (the shared rules), remembered for the
/// session (a few dozen, oldest forgotten first), and requests are spaced to
/// Apple's guidance by a `RateWindow`.
public actor ItunesDirectory: PodcastDirectory {
    private static let searchURL = "https://itunes.apple.com/search"
    private static let lookupURL = "https://itunes.apple.com/lookup"
    /// Answers are small (about 2 KB a show); anything far larger is not one.
    private static let maxBytes = 2 << 20
    private static let cacheSize = 48

    private let web: any WebClient
    /// The storefront whose directory is asked (`US`, `CA`…): availability differs.
    public let country: String
    private let limit: Int
    private var window: RateWindow
    private let start = ContinuousClock.now
    private let sleep: @Sendable (Duration) async throws -> Void
    private var cache: [String: [DirectoryShow]] = [:]
    private var cacheOrder: [String] = []

    /// `window` and `sleep` are for tests; the defaults follow Apple's guidance.
    public init(
        web: any WebClient = URLSessionWebClient(), country: String = ItunesDirectory.storefront(), limit: Int = 25
    ) {
        self.init(web: web, country: country, limit: limit, window: .apple) { try await Task.sleep(for: $0) }
    }

    init(
        web: any WebClient, country: String, limit: Int, window: RateWindow,
        sleep: @escaping @Sendable (Duration) async throws -> Void
    ) {
        self.web = web
        self.country = country
        self.limit = limit
        self.window = window
        self.sleep = sleep
    }

    /// The storefront for `locale`: its two-letter region, or `US` when it has none.
    public static func storefront(for locale: Locale = .current) -> String {
        guard let region = locale.region?.identifier, region.utf8.count == 2,
            region.utf8.allSatisfy({ (0x41...0x5A).contains($0) })
        else { return "US" }
        return region
    }

    public func search(_ terms: String) async throws(DirectoryError) -> [DirectoryShow] {
        let query = [
            URLQueryItem(name: "media", value: "podcast"), URLQueryItem(name: "entity", value: "podcast"),
            URLQueryItem(name: "term", value: terms), URLQueryItem(name: "limit", value: String(limit)),
            URLQueryItem(name: "country", value: country),
        ]
        return try await answer(Self.searchURL, query, key: "search:" + terms.lowercased())
    }

    public func lookup(_ id: Int64) async throws(DirectoryError) -> DirectoryShow? {
        let query = [
            URLQueryItem(name: "id", value: String(id)), URLQueryItem(name: "entity", value: "podcast"),
            URLQueryItem(name: "country", value: country),
        ]
        // A lookup by id answers with that show, or with nothing usable.
        return try await answer(Self.lookupURL, query, key: "lookup:\(id)").first { $0.id == id }
    }

    /// The shows in the answer to `base?query`, from the cache when it was asked before.
    private func answer(
        _ base: String, _ query: [URLQueryItem], key: String
    ) async throws(DirectoryError)
        -> [DirectoryShow]
    {
        if let cached = cache[key] { return cached }
        guard var components = URLComponents(string: base) else { throw DirectoryError(.failed, "Bad address.") }
        components.queryItems = query
        // URLComponents leaves "+" alone, and the API reads it as a space: "C++" would be "C".
        components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        guard let url = components.url else { throw DirectoryError(.failed, "Bad address.") }

        try await waitForTurn()
        let response = try await web.get(url, headers: ["Accept": "application/json"], maxBytes: Self.maxBytes)
        switch response.status {
        case 200..<300: break
        // Apple answers a client over its limit with 403 (sometimes 429); 503 when it is down.
        case 403, 429, 503:
            SonicLog.search.warning("the directory refused a request (\(response.status))")
            throw .busy
        default:
            throw DirectoryError(.failed, "The directory answered \(response.status).")
        }
        let shows: [DirectoryShow]
        do {
            shows = try DirectoryAnswer.read(response.body)
        } catch {
            SonicLog.search.error("the directory's answer could not be read (\(error.description, privacy: .public))")
            throw DirectoryError(.unreadable, "The directory’s answer could not be read.")
        }
        SonicLog.search.debug("directory \(key, privacy: .private): \(shows.count) shows")
        remember(shows, for: key)
        return shows
    }

    /// Waits until the rate window lets another request go.
    private func waitForTurn() async throws(DirectoryError) {
        let now = ContinuousClock.now - start
        let wait = window.reserve(at: now)
        guard wait > .zero else { return }
        SonicLog.search.debug("waiting \(wait.description, privacy: .public) for the directory's rate limit")
        do {
            try await sleep(wait)
        } catch {
            // Cancelled while waiting (the person typed on): the request never went.
            window.release(now + wait)
            throw DirectoryError(.failed, "Cancelled.")
        }
    }

    private func remember(_ shows: [DirectoryShow], for key: String) {
        if cache.updateValue(shows, forKey: key) == nil { cacheOrder.append(key) }
        while cacheOrder.count > Self.cacheSize { cache[cacheOrder.removeFirst()] = nil }
    }
}
