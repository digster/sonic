import Foundation
import SonicModel
import Synchronization

/// What fetching a feed gave.
public enum FetchResult: Sendable, Equatable {
    case fetched(FetchedFeed)
    /// 304: unchanged since the validators were issued.
    case notModified
}

/// A feed's bytes and what the server said about them.
public struct FetchedFeed: Sendable, Equatable {
    public var bytes: [UInt8]
    /// The address the feed was finally read from, after any redirects.
    public var finalURL: String
    /// True when there was at least one redirect and every one was permanent
    /// (301 or 308): the feed has moved, and the show should follow it.
    public var movedPermanently: Bool
    public var etag: String?
    public var lastModified: String?

    public init(
        bytes: [UInt8], finalURL: String, movedPermanently: Bool = false, etag: String? = nil,
        lastModified: String? = nil
    ) {
        self.bytes = bytes
        self.finalURL = finalURL
        self.movedPermanently = movedPermanently
        self.etag = etag
        self.lastModified = lastModified
    }
}

/// Why a feed could not be fetched; `message` is written to be shown.
public struct FeedFetchError: Error, Sendable, Equatable, CustomStringConvertible {
    public let message: String

    public init(_ message: String) {
        self.message = message
    }

    public var description: String { message }
}

/// Downloads feeds. The library takes one of these, so tests hand it canned feeds.
public protocol FeedTransport: Sendable {
    /// Fetches `url`, conditionally when validators from an earlier fetch are given.
    func fetch(_ url: String, etag: String?, lastModified: String?) async throws(FeedFetchError) -> FetchResult
}

/// Fetches feeds with `URLSession`.
///
/// - Conditional requests (ETag and Last-Modified) keep refreshes cheap. The
///   session has no URL cache of its own, so a 304 reaches the library instead
///   of being replaced by a cached copy it would then read again.
/// - Bodies over `maxBytes` are abandoned (the largest surveyed feed was 15 MB).
/// - No cookies are kept or sent, and the user agent names only the app.
public struct URLSessionFeedFetcher: FeedTransport {
    /// A generic client name: requests say nothing about the person listening.
    public static let userAgent = "Sonic/0.1 (podcast app; macOS)"

    private let session: URLSession
    private let maxBytes: Int

    /// `configuration` is for tests (a stub `URLProtocol`); the defaults suit the app.
    public init(configuration: URLSessionConfiguration = Self.defaultConfiguration(), maxBytes: Int = 64 << 20) {
        session = URLSession(configuration: configuration)
        self.maxBytes = maxBytes
    }

    /// The app's configuration: no cache, no cookies, Sonic's user agent, and
    /// timeouts that let a slow publisher finish without hanging a refresh forever.
    public static func defaultConfiguration() -> URLSessionConfiguration {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.timeoutIntervalForRequest = 30
        configuration.timeoutIntervalForResource = 120
        configuration.httpAdditionalHeaders = ["User-Agent": userAgent]
        return configuration
    }

    public func fetch(_ url: String, etag: String?, lastModified: String?) async throws(FeedFetchError) -> FetchResult {
        guard let address = URL(string: url), let scheme = address.scheme?.lowercased(),
            scheme == "https" || scheme == "http"
        else { throw FeedFetchError("not a web address: \(url)") }
        var request = URLRequest(url: address)
        if let etag { request.setValue(etag, forHTTPHeaderField: "If-None-Match") }
        if let lastModified { request.setValue(lastModified, forHTTPHeaderField: "If-Modified-Since") }

        let redirects = RedirectRecorder()
        do {
            let (body, response) = try await session.bytes(for: request, delegate: redirects)
            guard let http = response as? HTTPURLResponse else {
                throw FeedFetchError("the server's answer was not HTTP")
            }
            if http.statusCode == 304 { return .notModified }
            guard (200..<300).contains(http.statusCode) else {
                throw FeedFetchError("the server answered \(http.statusCode)")
            }
            if http.expectedContentLength > maxBytes { throw tooLarge }
            var bytes: [UInt8] = []
            bytes.reserveCapacity(Int(clamping: max(0, min(http.expectedContentLength, Int64(maxBytes)))))
            for try await byte in body {
                bytes.append(byte)
                if bytes.count > maxBytes { throw tooLarge }
            }
            let codes = redirects.statusCodes
            return .fetched(
                FetchedFeed(
                    bytes: bytes,
                    finalURL: http.url?.absoluteString ?? url,
                    movedPermanently: !codes.isEmpty && codes.allSatisfy { $0 == 301 || $0 == 308 },
                    etag: http.value(forHTTPHeaderField: "ETag"),
                    lastModified: http.value(forHTTPHeaderField: "Last-Modified")))
        } catch let error as FeedFetchError {
            throw error
        } catch let error as URLError {
            throw FeedFetchError(error.localizedDescription)
        } catch {
            throw FeedFetchError("could not fetch \(url): \(error.localizedDescription)")
        }
    }

    private var tooLarge: FeedFetchError {
        FeedFetchError(
            "the feed is larger than \(ByteCountFormatter.string(fromByteCount: Int64(maxBytes), countStyle: .memory))")
    }
}

/// Records the status of every redirect on the way to a feed, so the fetcher can
/// tell a feed that moved (only permanent redirects) from one that is only routed
/// elsewhere today (any temporary redirect).
private final class RedirectRecorder: NSObject, URLSessionTaskDelegate, Sendable {
    private let codes = Mutex<[Int]>([])

    var statusCodes: [Int] { codes.withLock { $0 } }

    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest
    ) async -> URLRequest? {
        codes.withLock { $0.append(response.statusCode) }
        return request
    }
}
