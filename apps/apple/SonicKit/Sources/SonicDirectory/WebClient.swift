import Foundation
import SonicModel

/// Why search could not get an answer; `message` is written to be shown.
public struct DirectoryError: Error, Sendable, Equatable, CustomStringConvertible {
    public enum Kind: Sendable {
        /// No network.
        case offline
        /// The service is refusing requests for now (rate limited or down).
        case busy
        /// It answered, but not with something Sonic can read.
        case unreadable
        /// Anything else: a timeout, a refused connection, an unexpected status.
        case failed
    }

    public let kind: Kind
    public let message: String

    public init(_ kind: Kind, _ message: String) {
        self.kind = kind
        self.message = message
    }

    public var description: String { message }

    static let offline = DirectoryError(.offline, "You’re offline. Search needs the internet.")
    static let busy = DirectoryError(.busy, "The directory is busy. Try again in a minute.")
}

/// An HTTP answer: its status and body.
public struct WebResponse: Sendable, Equatable {
    public let status: Int
    public let body: [UInt8]

    public init(status: Int, body: [UInt8]) {
        self.status = status
        self.body = body
    }
}

/// Fetches web pages and API answers for search. The directory and the Spotify
/// page reader take one of these, so tests hand them canned answers.
public protocol WebClient: Sendable {
    /// GETs `url`. Throws only when no HTTP answer arrived; any status is returned.
    func get(_ url: URL, headers: [String: String], maxBytes: Int) async throws(DirectoryError) -> WebResponse
}

/// The app's `WebClient`: an ephemeral `URLSession` with no cache and no cookies,
/// whose user agent names only the app.
public struct URLSessionWebClient: WebClient {
    private let session: URLSession

    /// `configuration` is for tests (a stub `URLProtocol`); the default suits the app.
    public init(configuration: URLSessionConfiguration = Self.defaultConfiguration()) {
        session = URLSession(configuration: configuration)
    }

    public static func defaultConfiguration() -> URLSessionConfiguration {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        // Search is interactive: a slow answer should fail soon and say so.
        configuration.timeoutIntervalForRequest = 15
        configuration.timeoutIntervalForResource = 30
        configuration.httpAdditionalHeaders = ["User-Agent": UserAgent.sonic]
        return configuration
    }

    public func get(_ url: URL, headers: [String: String], maxBytes: Int) async throws(DirectoryError) -> WebResponse {
        var request = URLRequest(url: url)
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        do {
            let (stream, response) = try await session.bytes(for: request)
            guard let http = response as? HTTPURLResponse else {
                throw DirectoryError(.unreadable, "The answer was not HTTP.")
            }
            var body: [UInt8] = []
            body.reserveCapacity(Int(clamping: max(0, min(http.expectedContentLength, Int64(maxBytes)))))
            for try await byte in stream {
                body.append(byte)
                if body.count > maxBytes { throw DirectoryError(.unreadable, "The answer was too large.") }
            }
            return WebResponse(status: http.statusCode, body: body)
        } catch let error as DirectoryError {
            throw error
        } catch is CancellationError {
            throw DirectoryError(.failed, "Cancelled.")
        } catch let error as URLError {
            throw Self.directoryError(for: error)
        } catch {
            throw DirectoryError(.failed, error.localizedDescription)
        }
    }

    /// What a failed connection means to the person searching.
    static func directoryError(for error: URLError) -> DirectoryError {
        switch error.code {
        case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed, .internationalRoamingOff:
            .offline
        case .timedOut:
            DirectoryError(.failed, "The answer took too long. Try again.")
        case .cancelled:
            DirectoryError(.failed, "Cancelled.")
        default:
            DirectoryError(.failed, error.localizedDescription)
        }
    }
}
