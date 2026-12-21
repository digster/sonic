import Foundation
import Synchronization
import Testing

@testable import SonicDirectory

/// A `WebClient` with canned answers by path; it records every request.
final class FakeWeb: WebClient {
    struct Request: Sendable {
        let url: URL
        let headers: [String: String]
    }

    private let state = Mutex<(answers: [String: WebResponse], requests: [Request])>(([:], []))
    private let failure: DirectoryError?

    init(failure: DirectoryError? = nil) {
        self.failure = failure
    }

    /// Answers requests whose path is `path` (`/search`, `/lookup`, `/show/<id>`).
    func answer(_ path: String, status: Int = 200, body: String) {
        state.withLock { $0.answers[path] = WebResponse(status: status, body: Array(body.utf8)) }
    }

    var requests: [Request] { state.withLock { $0.requests } }

    func get(_ url: URL, headers: [String: String], maxBytes: Int) async throws(DirectoryError) -> WebResponse {
        if let failure { throw failure }
        return state.withLock {
            $0.requests.append(Request(url: url, headers: headers))
            return $0.answers[url.path] ?? WebResponse(status: 404, body: [])
        }
    }
}

/// A directory answer with one show per (id, title).
func answer(_ shows: (Int64, String)...) -> String {
    let results = shows.map { id, title in
        #"{"kind":"podcast","collectionId":\#(id),"collectionName":"\#(title)","feedUrl":"https://feeds.example.com/\#(id).xml"}"#
    }
    return #"{"resultCount":\#(shows.count),"results":[\#(results.joined(separator: ","))]}"#
}

@Suite("The iTunes directory")
struct ItunesDirectoryTests {
    private func directory(_ web: FakeWeb, window: RateWindow = .apple) -> ItunesDirectory {
        ItunesDirectory(web: web, country: "CA", limit: 25, window: window) { _ in }
    }

    @Test("search asks for podcasts in the storefront, with + kept as a plus")
    func searchQuery() async throws {
        let web = FakeWeb()
        web.answer("/search", body: answer((1, "C++ Weekly")))
        let shows = try await directory(web).search("C++ weekly")
        #expect(shows.map(\.title) == ["C++ Weekly"])
        let url = try #require(web.requests.first?.url)
        #expect(url.host() == "itunes.apple.com")
        let items = Dictionary(
            uniqueKeysWithValues: (URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []).map {
                ($0.name, $0.value ?? "")
            })
        #expect(
            items == ["media": "podcast", "entity": "podcast", "term": "C++ weekly", "limit": "25", "country": "CA"])
        #expect(url.absoluteString.contains("term=C%2B%2B%20weekly"))
    }

    @Test("an answer is remembered: the same words, in any case, are asked once")
    func cache() async throws {
        let web = FakeWeb()
        web.answer("/search", body: answer((1, "Copper Hour")))
        let finder = directory(web)
        _ = try await finder.search("copper hour")
        _ = try await finder.search("Copper Hour")
        #expect(web.requests.count == 1)
    }

    @Test("a lookup gives the show with that id, or nil")
    func lookup() async throws {
        let web = FakeWeb()
        web.answer("/lookup", body: answer((7, "Paper Rockets")))
        let finder = directory(web)
        #expect(try await finder.lookup(7)?.title == "Paper Rockets")
        #expect(try await finder.lookup(8) == nil)  // the answer is about another show
        let query = try #require(web.requests.first?.url.query())
        #expect(query.contains("id=7") && query.contains("entity=podcast"))
    }

    @Test(
        "statuses become errors the window can explain",
        arguments: [(403, DirectoryError.Kind.busy), (429, .busy), (503, .busy), (500, .failed), (404, .failed)])
    func statuses(status: Int, kind: DirectoryError.Kind) async {
        let web = FakeWeb()
        web.answer("/search", status: status, body: "")
        await #expect {
            try await directory(web).search("copper")
        } throws: { ($0 as? DirectoryError)?.kind == kind }
    }

    @Test("an answer that is not a directory answer is unreadable")
    func unreadable() async {
        let web = FakeWeb()
        web.answer("/search", body: "<html>Service Unavailable</html>")
        await #expect {
            try await directory(web).search("copper")
        } throws: { ($0 as? DirectoryError)?.kind == .unreadable }
    }

    @Test("the storefront is the region's two letters, else US")
    func storefront() {
        #expect(ItunesDirectory.storefront(for: Locale(identifier: "en_CA")) == "CA")
        #expect(ItunesDirectory.storefront(for: Locale(identifier: "fr_FR")) == "FR")
        #expect(ItunesDirectory.storefront(for: Locale(identifier: "en_001")) == "US")
        #expect(ItunesDirectory.storefront(for: Locale(identifier: "en")) == "US")
    }

    @Test("requests over the limit wait for the window")
    func rateLimitedRequestsWait() async throws {
        let web = FakeWeb()
        for path in ["/search"] { web.answer(path, body: answer((1, "One"))) }
        let waits = Mutex<[Duration]>([])
        let finder = ItunesDirectory(web: web, country: "US", limit: 5, window: RateWindow(limit: 2, per: .seconds(60)))
        {
            wait in waits.withLock { $0.append(wait) }
        }
        _ = try await finder.search("one")
        _ = try await finder.search("two")
        _ = try await finder.search("three")  // the third in a minute waits
        #expect(waits.withLock { $0.count } == 1)
        #expect(waits.withLock { $0[0] } > .seconds(59))
    }

    @Test("a wait that is cancelled (the person typed on) sends nothing")
    func cancelledWait() async throws {
        let web = FakeWeb()
        web.answer("/search", body: answer((1, "One")))
        let finder = ItunesDirectory(web: web, country: "US", limit: 5, window: RateWindow(limit: 1, per: .seconds(60)))
        {
            _ in throw CancellationError()
        }
        _ = try await finder.search("one")
        await #expect {
            try await finder.search("two")
        } throws: { ($0 as? DirectoryError)?.kind == .failed }
        #expect(web.requests.count == 1)
    }
}

/// Answers every request from a table by URL, through the real `URLSession`.
final class StubWebProtocol: URLProtocol, @unchecked Sendable {
    private static let routes = Mutex<[String: (Int, Data)]>([:])
    private static let seen = Mutex<[URLRequest]>([])

    static func route(_ url: String, status: Int = 200, body: Data) {
        routes.withLock { $0[url] = (status, body) }
    }

    static func requests(to host: String) -> [URLRequest] {
        seen.withLock { $0.filter { $0.url?.host == host } }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.seen.withLock { $0.append(request) }
        let url = request.url!
        let (status, body) = Self.routes.withLock { $0[url.absoluteString] } ?? (404, Data())
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: [:])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: body)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

@Suite("The web client")
struct URLSessionWebClientTests {
    let client: URLSessionWebClient = {
        let configuration = URLSessionWebClient.defaultConfiguration()
        configuration.protocolClasses = [StubWebProtocol.self]
        return URLSessionWebClient(configuration: configuration)
    }()

    @Test("it sends Sonic's user agent and the given headers, and returns any status")
    func headersAndStatus() async throws {
        let url = "https://client.example.com/page"
        StubWebProtocol.route(url, status: 418, body: Data("teapot".utf8))
        let response = try await client.get(
            try #require(URL(string: url)), headers: ["Accept-Language": "en"], maxBytes: 100)
        #expect(response == WebResponse(status: 418, body: Array("teapot".utf8)))
        let request = try #require(StubWebProtocol.requests(to: "client.example.com").first)
        #expect(request.value(forHTTPHeaderField: "User-Agent") == "Sonic/0.1 (podcast app; macOS)")
        #expect(request.value(forHTTPHeaderField: "Accept-Language") == "en")
        #expect(request.value(forHTTPHeaderField: "Cookie") == nil)
    }

    @Test("an answer over the size limit is refused")
    func tooLarge() async throws {
        let url = "https://large.example.com/page"
        StubWebProtocol.route(url, body: Data(repeating: 0x41, count: 101))
        let address = try #require(URL(string: url))
        await #expect {
            try await client.get(address, headers: [:], maxBytes: 100)
        } throws: { ($0 as? DirectoryError)?.kind == .unreadable }
    }

    @Test(
        "connection failures read as the person would put them",
        arguments: [
            (URLError.Code.notConnectedToInternet, DirectoryError.Kind.offline), (.networkConnectionLost, .offline),
            (.timedOut, .failed), (.cannotFindHost, .failed),
        ])
    func failures(code: URLError.Code, kind: DirectoryError.Kind) {
        #expect(URLSessionWebClient.directoryError(for: URLError(code)).kind == kind)
    }
}

@Suite("The rate window")
struct RateWindowTests {
    @Test("up to the limit goes at once; the next waits for the oldest to leave the window")
    func window() {
        var window = RateWindow(limit: 3, per: .seconds(60))
        #expect(window.reserve(at: .seconds(0)) == .zero)
        #expect(window.reserve(at: .seconds(1)) == .zero)
        #expect(window.reserve(at: .seconds(2)) == .zero)
        #expect(window.reserve(at: .seconds(3)) == .seconds(57))  // goes at 60
        #expect(window.reserve(at: .seconds(4)) == .seconds(57))  // goes at 61
        // Long after, the window is empty again.
        #expect(window.reserve(at: .seconds(200)) == .zero)
        #expect(window.sent == [.seconds(200)])
    }

    @Test("a released reservation frees its place")
    func release() {
        var window = RateWindow(limit: 1, per: .seconds(60))
        #expect(window.reserve(at: .seconds(0)) == .zero)
        let wait = window.reserve(at: .seconds(10))
        #expect(wait == .seconds(50))
        window.release(.seconds(60))
        #expect(window.sent == [.seconds(0)])
        #expect(window.reserve(at: .seconds(10)) == .seconds(50))
    }

    @Test("Apple's guidance: 20 a minute")
    func apple() {
        var window = RateWindow.apple
        for second in 0..<20 { #expect(window.reserve(at: .seconds(second)) == .zero) }
        #expect(window.reserve(at: .seconds(20)) == .seconds(40))
    }
}
