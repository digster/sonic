import Foundation
import SonicModel

/// Why Spotify did not give what was asked; `message` is written to be shown.
public struct SpotifyError: Error, Sendable, Equatable, CustomStringConvertible {
    public enum Kind: Sendable {
        /// No network.
        case offline
        /// Spotify is refusing requests for now (rate limited, over quota, or down).
        case busy
        /// The owner said no, or signing in did not work.
        case signIn
        /// The app or the account may not do this.
        case refused
        /// It answered, but not with something Sonic can read.
        case unreadable
        /// Anything else: a timeout, an unexpected status.
        case failed
    }

    public let kind: Kind
    public let message: String
    /// How long Spotify wants no more requests, when it said so.
    public let retryAfterSeconds: Int?

    public init(_ kind: Kind, _ message: String, retryAfterSeconds: Int? = nil) {
        self.kind = kind
        self.message = message
        self.retryAfterSeconds = retryAfterSeconds
    }

    public var description: String { message }
}

/// An HTTP answer from Spotify, whole.
struct SpotifyAnswer: Sendable {
    let status: Int
    let body: [UInt8]
    let retryAfterSeconds: Int?
}

/// Sends requests to Spotify and turns connection failures into `SpotifyError`.
/// Statuses are the caller's.
struct SpotifyHTTP: Sendable {
    /// A page of 50 episodes, each with its whole description, is some 500 KB.
    private static let maxBytes = 16 << 20
    private let session: URLSession

    init(configuration: URLSessionConfiguration) {
        session = URLSession(configuration: configuration)
    }

    /// No cache, no cookies, and Sonic's generic user agent.
    static func defaultConfiguration() -> URLSessionConfiguration {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.timeoutIntervalForRequest = 30
        configuration.timeoutIntervalForResource = 60
        configuration.httpAdditionalHeaders = ["User-Agent": UserAgent.sonic]
        return configuration
    }

    func send(_ request: URLRequest) async throws -> SpotifyAnswer {
        do {
            let (body, response) = try await session.data(for: request, delegate: NoRedirects())
            guard let http = response as? HTTPURLResponse else {
                throw SpotifyError(.unreadable, "Spotify’s answer was not HTTP.")
            }
            guard body.count <= Self.maxBytes else {
                throw SpotifyError(.unreadable, "Spotify’s answer was too large.")
            }
            return SpotifyAnswer(
                status: http.statusCode, body: Array(body),
                retryAfterSeconds: http.value(forHTTPHeaderField: "Retry-After").flatMap { Int($0) })
        } catch let error as SpotifyError {
            throw error
        } catch {
            if Task.isCancelled || error is CancellationError || (error as? URLError)?.code == .cancelled {
                throw CancellationError()
            }
            switch (error as? URLError)?.code {
            case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed, .internationalRoamingOff:
                throw SpotifyError(.offline, "You’re offline. Spotify needs the internet.")
            case .timedOut:
                throw SpotifyError(.failed, "Spotify took too long to answer. Try again.")
            default:
                throw SpotifyError(.failed, "Spotify could not be reached: \(error.localizedDescription)")
            }
        }
    }
}

/// Follows no redirect: requests carry the owner's token or sign-in code, which
/// must not go anywhere but the address they were made for.
private final class NoRedirects: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest
    ) async -> URLRequest? { nil }
}
