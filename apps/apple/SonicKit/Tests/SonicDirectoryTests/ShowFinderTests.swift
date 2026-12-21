import Foundation
import Testing

@testable import SonicDirectory

@Suite("Finding shows from what was typed or pasted")
struct ShowFinderTests {
    static let showID = "2mTUnDkuKUkhiueKcVWoP0"

    private func finder(_ web: FakeWeb) -> ShowFinder {
        ShowFinder(
            directory: ItunesDirectory(web: web, country: "US", limit: 25, window: .apple) { _ in },
            spotify: WebSpotifyPages(web: web))
    }

    @Test("words search the directory")
    func words() async throws {
        let web = FakeWeb()
        web.answer("/search", body: answer((1, "Copper Hour"), (2, "Copper Hour Extra")))
        let outcome = try await finder(web).find(.classify("  copper   hour "))
        guard case .shows(let shows, .search("copper hour")) = outcome else {
            Issue.record("unexpected \(outcome)")
            return
        }
        #expect(shows.map(\.id) == [1, 2])
    }

    @Test("nothing, or a single character, asks nothing")
    func tooShort() async throws {
        let web = FakeWeb()
        #expect(try await finder(web).find(.classify("")) == .nothing)
        #expect(try await finder(web).find(.classify("q")) == .nothing)
        #expect(web.requests.isEmpty)
    }

    @Test("a feed address passes through without a request")
    func feed() async throws {
        let web = FakeWeb()
        #expect(try await finder(web).find(.classify("feed://example.com/rss")) == .feed("https://example.com/rss"))
        #expect(web.requests.isEmpty)
    }

    @Test("an Apple Podcasts link looks its show up")
    func apple() async throws {
        let web = FakeWeb()
        let body = answer((1_500_000_001, "Copper Hour"))
        web.answer("/lookup", body: body)
        let outcome = try await finder(web).find(
            .classify("https://podcasts.apple.com/us/podcast/copper-hour/id1500000001?i=1000700000001"))
        #expect(outcome == .shows(try DirectoryAnswer.read(Array(body.utf8)), .appleLink))
    }

    @Test("an Apple Podcasts show without a public feed cannot be followed")
    func appleWithoutFeed() async throws {
        let web = FakeWeb()
        web.answer("/lookup", body: #"{"resultCount":1,"results":[{"kind":"podcast","collectionId":5}]}"#)
        let outcome = try await finder(web).find(.apple(5))
        guard case .unusable(let message) = outcome else {
            Issue.record("unexpected \(outcome)")
            return
        }
        #expect(message.contains("no public feed"))
    }

    @Test("a Spotify show link reads the page in English, then searches for the show's name")
    func spotifyShow() async throws {
        let web = FakeWeb()
        web.answer(
            "/show/\(Self.showID)",
            body:
                #"<meta property="og:title" content="Copper Hour"><meta property="og:description" content="Podcast · Wren Audio · Stories">"#
        )
        web.answer("/search", body: answer((1, "Copper Hour")))
        let outcome = try await finder(web).find(.classify("https://open.spotify.com/show/\(Self.showID)?si=x"))
        guard case .shows(let shows, .spotify(let name)) = outcome else {
            Issue.record("unexpected \(outcome)")
            return
        }
        #expect(name == SpotifyShowName(title: "Copper Hour", publisher: "Wren Audio"))
        #expect(shows.map(\.id) == [1])
        let page = try #require(web.requests.first)
        #expect(page.url.absoluteString == "https://open.spotify.com/show/\(Self.showID)")
        #expect(page.headers["Accept-Language"] == "en")
        let term = URLComponents(url: try #require(web.requests.last?.url), resolvingAgainstBaseURL: false)?
            .queryItems?.first { $0.name == "term" }?.value
        #expect(term == "Copper Hour")
    }

    @Test("a Spotify episode link searches for its show")
    func spotifyEpisode() async throws {
        let web = FakeWeb()
        web.answer(
            "/episode/\(Self.showID)",
            body:
                #"<meta property="og:title" content="Why bridges hum"><meta property="og:description" content="Copper Hour · Episode">"#
        )
        web.answer("/search", body: answer((1, "Copper Hour")))
        let outcome = try await finder(web).find(.spotifyEpisode(Self.showID))
        guard case .shows(_, .spotify(let name)) = outcome else {
            Issue.record("unexpected \(outcome)")
            return
        }
        #expect(name.title == "Copper Hour")
    }

    @Test("a Spotify page that names no show says so; a missing one is an error")
    func spotifyFailures() async throws {
        let web = FakeWeb()
        web.answer("/show/\(Self.showID)", body: "<html><title>Oops</title></html>")
        guard case .unusable = try await finder(web).find(.spotifyShow(Self.showID)) else {
            Issue.record("expected unusable")
            return
        }
        await #expect {
            try await finder(web).find(.spotifyEpisode(Self.showID))
        } throws: { ($0 as? DirectoryError)?.message.contains("no episode") == true }
    }

    @Test(
        "links Sonic cannot use explain themselves without a request",
        arguments: [
            "https://open.spotify.com/playlist/37i9dQZF1DXcBWIGoYBM5M", "https://podcasts.apple.com/us/browse",
            "ftp://example.com/rss",
        ])
    func unusable(text: String) async throws {
        let web = FakeWeb()
        guard case .unusable(let message) = try await finder(web).find(.classify(text)) else {
            Issue.record("expected unusable")
            return
        }
        #expect(!message.isEmpty)
        #expect(web.requests.isEmpty)
    }

    @Test("no network is an offline error")
    func offline() async {
        let web = FakeWeb(failure: URLSessionWebClient.directoryError(for: URLError(.notConnectedToInternet)))
        await #expect {
            try await finder(web).find(.terms("copper"))
        } throws: { ($0 as? DirectoryError)?.kind == .offline }
    }
}
