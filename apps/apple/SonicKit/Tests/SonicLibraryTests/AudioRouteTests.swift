import Foundation
import SonicModel
import SwiftData
import Synchronization
import Testing

@testable import SonicLibrary

/// Answers for a web in which only the addresses it was told of exist.
private final class StubWeb: URLProtocol {
    enum Answer {
        case status(Int)
        case redirect(String)
        case failure(URLError.Code)
    }

    private static let answers = Mutex<[String: Answer]>([:])
    private static let seen = Mutex<[String]>([])

    static func add(_ web: KeyValuePairs<String, Answer>) {
        answers.withLock { for (url, answer) in web { $0[url] = answer } }
    }

    /// What was asked for at `host` and the names under it, in order.
    static func asked(_ host: String) -> [String] {
        seen.withLock { $0.filter { URL(string: $0)?.host()?.hasSuffix(host) == true } }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let address = request.url!.absoluteString
        Self.seen.withLock { $0.append(address) }
        func respond(_ status: Int, _ headers: [String: String] = [:]) -> HTTPURLResponse {
            HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)!
        }
        switch Self.answers.withLock({ $0[address] }) {
        case .redirect(let to)?:
            let response = respond(302, ["Location": to])
            var next = request
            next.url = URL(string: to, relativeTo: request.url)
            client?.urlProtocol(self, wasRedirectedTo: next, redirectResponse: response)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocolDidFinishLoading(self)
        case .failure(let code)?: client?.urlProtocol(self, didFailWithError: URLError(code))
        case let answer:
            let status = if case .status(let status)? = answer { status } else { 404 }
            client?.urlProtocol(self, didReceive: respond(status), cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data("ab".utf8))
            client?.urlProtocolDidFinishLoading(self)
        }
    }

    override func stopLoading() {}

    static func route(clock: any ChangeClock = SystemClock()) -> AudioRoute {
        let configuration = URLSessionFeedFetcher.defaultConfiguration()
        configuration.protocolClasses = [StubWeb.self]
        return AudioRoute(configuration: configuration, clock: clock)
    }
}

/// Audio is had over https, whatever the redirects say. The phone's `AudioClientTest` has the same cases.
@Suite("Where audio is had from")
struct AudioRouteTests {
    /// Each test's own hosts, so that they do not share the stub's answers.
    private let host = "\(UUID().uuidString.prefix(8).lowercased()).example"

    private func url(_ text: String) -> URL { URL(string: text)! }

    @Test("a plain address becomes https, and that is all when it answers")
    func secure() async {
        StubWeb.add(["https://\(host)/1.mp3": .status(206)])
        #expect(await StubWeb.route().best(for: url("http://\(host)/1.mp3")) == url("https://\(host)/1.mp3"))
    }

    @Test(
        "what fails over https is never asked for without",
        arguments: [
            StubWeb.Answer.status(403), .status(404), .status(503), .failure(.cannotConnectToHost),
            .failure(.secureConnectionFailed), .failure(.notConnectedToInternet),
        ])
    fileprivate func fails(_ answer: StubWeb.Answer) async {
        StubWeb.add(["https://\(host)/1.mp3": answer])
        #expect(await StubWeb.route().best(for: url("http://\(host)/1.mp3")) == url("https://\(host)/1.mp3"))
        #expect(StubWeb.asked(host) == ["https://\(host)/1.mp3"])
    }

    @Test("an address that is https in the feed is neither looked up nor changed")
    func untouched() async {
        for address in [url("https://\(host)/1.mp3"), url("http://\(host):8000/1.mp3"), url("file:///music/1.mp3")] {
            #expect(await StubWeb.route().best(for: address) == address)
        }
        #expect(StubWeb.asked(host) == [])
    }

    @Test("each redirect is asked for over https, as the BBC's needs, and the player is sent to where they end")
    func redirects() async {
        StubWeb.add([
            "https://bbc.\(host)/p0.mp3": .redirect("http://cdn.\(host)/ak/p0.mp3"),
            "https://cdn.\(host)/ak/p0.mp3": .redirect("/v1/p0.mp3"),
            "https://cdn.\(host)/v1/p0.mp3": .redirect("http://cdn.\(host)/media/p0.mp3"),
            "https://cdn.\(host)/media/p0.mp3": .status(206),
        ])
        let end = url("https://cdn.\(host)/media/p0.mp3")
        #expect(await StubWeb.route().best(for: url("http://bbc.\(host)/p0.mp3")) == end)
        #expect(StubWeb.asked(host).allSatisfy { $0.hasPrefix("https://") } && StubWeb.asked(host).count == 4)
    }

    @Test("a way that is https all along is left to the player, whose address then does not go stale")
    func leftAlone() async {
        StubWeb.add([
            "https://a.\(host)/1.mp3": .redirect("https://b.\(host)/1.mp3"), "https://b.\(host)/1.mp3": .status(206),
        ])
        #expect(await StubWeb.route().best(for: url("http://a.\(host)/1.mp3")) == url("https://a.\(host)/1.mp3"))
    }

    @Test("redirects in a circle end")
    func circle() async {
        StubWeb.add(["https://\(host)/1.mp3": .redirect("https://\(host)/1.mp3")])
        #expect(await StubWeb.route().best(for: url("http://\(host)/1.mp3")) == url("https://\(host)/1.mp3"))
    }

    @Test("what was found is kept for ten minutes")
    func kept() async {
        StubWeb.add(["https://\(host)/1.mp3": .status(206)])
        let clock = TestClock()
        let route = StubWeb.route(clock: clock)
        for _ in 0..<3 { _ = await route.best(for: url("http://\(host)/1.mp3")) }
        #expect(StubWeb.asked(host).count == 1)
        clock.advance(minutes: 10)
        _ = await route.best(for: url("http://\(host)/1.mp3"))
        #expect(StubWeb.asked(host).count == 2)
    }

    @Test("playing and downloading go the way over https; what is stored stays as the feed has it")
    func playable() async throws {
        StubWeb.add([
            "https://\(host)/old.mp3": .redirect("http://cdn.\(host)/old.mp3"),
            "https://cdn.\(host)/old.mp3": .status(206),
        ])
        let container = try ModelContainer.library(.inMemory)
        let transport = FakeTransport()
        let library = Library(container: container, transport: transport, audioRoute: StubWeb.route())
        transport.serve("https://a.example.com/feed", rss(items: [Item("old")]))
        guard case .followed(let showID, _) = await library.follow("https://a.example.com/feed")
        else { throw CancellationError() }
        let context = ModelContext(container)
        for episode in try context.fetch(FetchDescriptor<Episode>()) {
            episode.enclosureURL = "http://\(host)/old.mp3"
        }
        try context.save()
        let ref = EpisodeRef(showID: showID, guid: "old")
        #expect(await library.playable(ref)?.audioURL == url("https://cdn.\(host)/old.mp3"))
        let job = try #require(await library.requestDownload(ref, automatic: false))
        #expect(job.url == url("http://\(host)/old.mp3"))
        #expect(await library.audioRoute.best(for: job.url) == url("https://cdn.\(host)/old.mp3"))
    }
}
