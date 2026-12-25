import Foundation
import Synchronization
import Testing

@testable import SonicLibrary

/// Answers `URLSession` requests from a table, so the real fetcher runs with no
/// network. Tests run in parallel, so each one uses its own host.
final class StubURLProtocol: URLProtocol {
    struct Route {
        var status = 200
        var headers: [String: String] = [:]
        var body = Data()
        /// For a redirect: where to.
        var location: String?
        /// Instead of an answer.
        var failure: URLError.Code?
    }

    private static let routes = Mutex<[String: Route]>([:])
    private static let seen = Mutex<[URLRequest]>([])

    static func route(_ url: String, _ route: Route) {
        routes.withLock { $0[url] = route }
    }

    /// The requests that reached `host`, in order.
    static func requests(to host: String) -> [URLRequest] {
        seen.withLock { $0.filter { $0.url?.host == host } }
    }

    static func configuration() -> URLSessionConfiguration {
        let configuration = URLSessionFeedFetcher.defaultConfiguration()
        configuration.protocolClasses = [StubURLProtocol.self]
        return configuration
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.seen.withLock { $0.append(request) }
        let url = request.url!
        let route = Self.routes.withLock { $0[url.absoluteString] } ?? Route(status: 404)
        if let failure = route.failure {
            client?.urlProtocol(self, didFailWithError: URLError(failure))
            return
        }
        var headers = route.headers
        if let location = route.location { headers["Location"] = location }
        let response = HTTPURLResponse(
            url: url, statusCode: route.status, httpVersion: "HTTP/1.1", headerFields: headers)!
        if let location = route.location, let target = URL(string: location) {
            var next = request
            next.url = target
            client?.urlProtocol(self, wasRedirectedTo: next, redirectResponse: response)
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: route.body)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

@Suite("Fetching feeds")
struct FeedFetcherTests {
    let fetcher = URLSessionFeedFetcher(configuration: StubURLProtocol.configuration())

    @Test("a plain http address is asked for over https, which is all macOS allows, and is not one that moved")
    func plainAddress() async throws {
        let url = "https://plain.example.com/feed"
        StubURLProtocol.route(url, .init(body: Data("<rss><channel><item/></channel></rss>".utf8)))
        guard
            case .fetched(let feed) = try await fetcher.fetch(
                "http://plain.example.com/feed", etag: nil, lastModified: nil)
        else { throw CancellationError() }
        #expect(!feed.movedPermanently)
        #expect(!(try await fetcher.fetchHead("http://plain.example.com/feed")).isEmpty)
    }

    @Test("a feed comes back with its validators, and the next request is conditional")
    func conditional() async throws {
        let url = "https://conditional.example.com/feed"
        StubURLProtocol.route(
            url,
            .init(
                headers: ["ETag": "\"v1\"", "Last-Modified": "Fri, 18 Dec 2026 08:00:00 GMT"], body: Data("<rss/>".utf8)
            ))

        let first = try await fetcher.fetch(url, etag: nil, lastModified: nil)
        #expect(
            first
                == .fetched(
                    FetchedFeed(
                        bytes: Array("<rss/>".utf8), finalURL: url, etag: "\"v1\"",
                        lastModified: "Fri, 18 Dec 2026 08:00:00 GMT")))

        StubURLProtocol.route(url, .init(status: 304))
        #expect(
            try await fetcher.fetch(url, etag: "\"v1\"", lastModified: "Fri, 18 Dec 2026 08:00:00 GMT") == .notModified)
        let sent = try #require(StubURLProtocol.requests(to: "conditional.example.com").last)
        #expect(sent.value(forHTTPHeaderField: "If-None-Match") == "\"v1\"")
        #expect(sent.value(forHTTPHeaderField: "If-Modified-Since") == "Fri, 18 Dec 2026 08:00:00 GMT")
    }

    @Test("an error status, an oversized feed and a non-web address fail with a message")
    func failures() async throws {
        let url = "https://failures.example.com/feed"
        StubURLProtocol.route(url, .init(status: 500))
        await #expect(throws: FeedFetchError("the server answered 500")) {
            try await fetcher.fetch(url, etag: nil, lastModified: nil)
        }

        let small = URLSessionFeedFetcher(configuration: StubURLProtocol.configuration(), maxBytes: 10)
        StubURLProtocol.route(url, .init(body: Data(repeating: 0x20, count: 11)))
        await #expect(throws: FeedFetchError.self) { try await small.fetch(url, etag: nil, lastModified: nil) }
        StubURLProtocol.route(url, .init(body: Data(repeating: 0x20, count: 10)))
        #expect(try await small.fetch(url, etag: nil, lastModified: nil) != .notModified)

        await #expect(throws: FeedFetchError.self) {
            try await fetcher.fetch("file:///etc/hosts", etag: nil, lastModified: nil)
        }
    }

    @Test("a damaged answer is told as one, and being offline as macOS puts it")
    func damaged() async throws {
        let fetcher = URLSessionFeedFetcher(configuration: StubURLProtocol.configuration())
        for (code, expected) in [
            (URLError.Code.cannotDecodeRawData, "the publisher’s server sent a damaged feed"),
            (.notConnectedToInternet, URLError(.notConnectedToInternet).localizedDescription),
        ] {
            let url = "https://damaged-\(-code.rawValue).example.com/feed"
            StubURLProtocol.route(url, .init(failure: code))
            let error = await #expect(throws: FeedFetchError.self) {
                try await fetcher.fetch(url, etag: nil, lastModified: nil)
            }
            #expect(error?.message == expected)
        }
    }

    @Test("only a chain of permanent redirects means the feed moved")
    func redirects() async throws {
        let host = "https://redirects.example.com"
        StubURLProtocol.route("\(host)/old", .init(status: 301, location: "\(host)/older"))
        StubURLProtocol.route("\(host)/older", .init(status: 308, location: "\(host)/new"))
        StubURLProtocol.route("\(host)/new", .init(body: Data("<rss/>".utf8)))
        StubURLProtocol.route("\(host)/today", .init(status: 302, location: "\(host)/older"))

        guard case .fetched(let moved) = try await fetcher.fetch("\(host)/old", etag: nil, lastModified: nil) else {
            Issue.record("nothing fetched")
            return
        }
        #expect(moved.movedPermanently)
        #expect(moved.finalURL == "\(host)/new")

        guard case .fetched(let routed) = try await fetcher.fetch("\(host)/today", etag: nil, lastModified: nil) else {
            Issue.record("nothing fetched")
            return
        }
        #expect(!routed.movedPermanently)
        #expect(routed.finalURL == "\(host)/new")

        guard case .fetched(let direct) = try await fetcher.fetch("\(host)/new", etag: nil, lastModified: nil) else {
            Issue.record("nothing fetched")
            return
        }
        #expect(!direct.movedPermanently)
    }
}
