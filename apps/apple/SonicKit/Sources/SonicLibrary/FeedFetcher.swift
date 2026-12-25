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

    /// Fetches the top of a feed, up to its first item, as a feed of its own: it says
    /// what the show is called, and a feed can be megabytes long.
    func fetchHead(_ url: String) async throws(FeedFetchError) -> [UInt8]
}

extension FeedTransport {
    public func fetchHead(_ url: String) async throws(FeedFetchError) -> [UInt8] {
        guard case .fetched(let feed) = try await fetch(url, etag: nil, lastModified: nil) else { return [] }
        return FeedHead.cut(feed.bytes) ?? feed.bytes
    }
}

/// The top of a feed, made whole again: what comes before the first item, with the
/// elements it is in closed.
enum FeedHead {
    private static let item = Array("<item".utf8)
    private static let end = Array("</channel></rss>".utf8)
    /// What can follow an element's name: white space, or the end of the tag.
    private static let afterName = Set(" \t\r\n>".utf8)

    /// What is before the first item of `feed`, as a feed without any; nil while there is no item in it.
    static func cut(_ feed: [UInt8]) -> [UInt8]? {
        feed.indices.first { endsItemTag(feed, at: $0) }.map { feed[..<($0 - item.count)] + end }
    }

    /// Whether the byte at `index` is the one after the name in an item's tag.
    static func endsItemTag(_ feed: [UInt8], at index: Int) -> Bool {
        index >= item.count && afterName.contains(feed[index]) && feed[(index - item.count)..<index] == item[...]
    }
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
    public static let userAgent = UserAgent.sonic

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
        guard let address = URL(toFetch: url), let scheme = address.scheme?.lowercased(),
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
            throw FeedFetchError(Self.message(for: error))
        } catch {
            throw FeedFetchError("could not fetch \(url): \(error.localizedDescription)")
        }
    }

    public func fetchHead(_ url: String) async throws(FeedFetchError) -> [UInt8] {
        guard let address = URL(toFetch: url) else { throw FeedFetchError("not a web address: \(url)") }
        do {
            let (body, response) = try await session.bytes(for: URLRequest(url: address))
            guard let status = (response as? HTTPURLResponse)?.statusCode, (200..<300).contains(status)
            else { throw FeedFetchError("the server did not hand it out") }
            var bytes: [UInt8] = []
            for try await byte in body {
                bytes.append(byte)
                if FeedHead.endsItemTag(bytes, at: bytes.count - 1) { break }
                if bytes.count > Self.maxHead { throw tooLarge }
            }
            body.task.cancel()  // the rest is not needed
            return FeedHead.cut(bytes) ?? bytes
        } catch let error as FeedFetchError {
            throw error
        } catch {
            throw FeedFetchError(error.localizedDescription)
        }
    }

    /// What went wrong, to be shown. macOS puts most of it well, but of a damaged answer it
    /// says "cannot decode raw data".
    private static func message(for error: URLError) -> String {
        switch error.code {
        case .cannotDecodeRawData, .cannotDecodeContentData, .cannotParseResponse:
            "the publisher’s server sent a damaged feed"
        default: error.localizedDescription
        }
    }

    /// Show notes of the show itself are never this long.
    private static let maxHead = 512 << 10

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
