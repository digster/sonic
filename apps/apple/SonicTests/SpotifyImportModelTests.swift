import Foundation
import SonicDirectory
import SonicLibrary
import SonicModel
import SonicSpotify
import SwiftData
import Synchronization
import Testing

@testable import Sonic

/// One followed show and two saved episodes, one of which is gone from the feed.
private nonisolated struct SmallSpotify: SpotifyLibrary, PodcastDirectory, FeedTransport {
    static let show = SpotifyShow(
        id: "s1", name: "Copper Hour", publisher: "Wren Audio", url: "https://open.spotify.com/show/s1")
    static let feedURL = "https://feeds.example.com/copper"

    func followedShows(found: @escaping @Sendable @concurrent (Int) async -> Void) async throws -> [SpotifyShow] {
        [Self.show, SpotifyShow(id: "s2", name: "Spotify Exclusive", url: "https://open.spotify.com/show/s2")]
    }

    func savedEpisodes(found: @escaping @Sendable @concurrent (Int) async -> Void) async throws -> [SpotifyEpisode] {
        ["One", "Gone"].map {
            SpotifyEpisode(id: $0, name: $0, releaseDate: Instant(year: 2026, month: 12, day: 18), show: Self.show)
        }
    }

    func search(_ terms: String) async throws(DirectoryError) -> [DirectoryShow] {
        terms == "Copper Hour"
            ? [DirectoryShow(id: 1, feedURL: Self.feedURL, title: "Copper Hour", author: "Wren Audio")] : []
    }

    func lookup(_ id: Int64) async throws(DirectoryError) -> DirectoryShow? { nil }

    func fetch(_ url: String, etag: String?, lastModified: String?) async throws(FeedFetchError) -> FetchResult {
        let feed = """
            <rss version="2.0"><channel><title>Copper Hour</title><item><guid>1</guid><title>One</title>\
            <pubDate>18 Dec 2026 05:00:00 GMT</pubDate><enclosure url="https://cdn.example.com/1.mp3"/></item>\
            </channel></rss>
            """
        return .fetched(FetchedFeed(bytes: Array(feed.utf8), finalURL: url))
    }
}

/// The import's window; the import itself is SonicKit's (`SpotifyImportTests`).
@MainActor
@Suite("The Spotify import's window")
struct SpotifyImportModelTests {
    private static let clientID = "0123456789abcdef0123456789abcdef"
    private let defaults: UserDefaults
    private let clients = SpotifyClientStore.inMemory()

    init() throws {
        defaults = try #require(UserDefaults(suiteName: "sonic-spotify-tests-\(UUID().uuidString)"))
    }

    private func model(
        signIn: @escaping @Sendable (String) async throws -> String = { _ in "token" }
    ) throws -> SpotifyImportModel {
        let fake = SmallSpotify()
        let library = Library(container: try ModelContainer.library(.inMemory), transport: fake)
        return SpotifyImportModel(clients: clients, defaults: defaults, signIn: signIn) { _, options in
            SpotifyImport(spotify: fake, directory: fake, library: library, options: options)
        }
    }

    private func until(_ condition: () -> Bool) async -> Bool {
        for _ in 0..<600 {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(5))
        }
        return condition()
    }

    private func isAtStart(_ model: SpotifyImportModel) -> Bool {
        if case .start = model.stage { true } else { false }
    }

    private func session(_ model: SpotifyImportModel) -> SpotifyImport? {
        if case .session(let session) = model.stage { session } else { nil }
    }

    @Test("a client id is checked, kept, and remembered by the next launch without asking the Keychain")
    func clientID() async throws {
        let first = try model()
        #expect(!first.hasClientID)
        #expect(await first.saveClientID("not one") != nil)
        #expect(!first.hasClientID)
        #expect(await first.saveClientID(" \(Self.clientID) ") == nil)
        #expect(first.hasClientID)
        #expect(try model().hasClientID)
    }

    @Test("signing in with the saved id starts reading; a finished import is done with once its window closes")
    func signIn() async throws {
        let used = Mutex<String?>(nil)
        let model = try model { id in
            used.withLock { $0 = id }
            return "token"
        }
        _ = await model.saveClientID(Self.clientID)
        model.options.episodes = false
        model.begin()
        #expect(await until { session(model)?.phase == .review && session(model)?.unsettledCount == 0 })
        #expect(used.withLock { $0 } == Self.clientID)
        #expect(session(model)?.episodes.isEmpty == true)

        // Closing the window in the middle of a review keeps it.
        model.windowClosed()
        #expect(session(model) != nil)
        await session(model)?.importSelection()
        model.windowClosed()
        #expect(isAtStart(model))
    }

    @Test("a sign-in that fails goes back and says why; the next try forgets it")
    func failure() async throws {
        let model = try model { _ in throw SpotifyError(.signIn, "No.") }
        _ = await model.saveClientID(Self.clientID)
        model.begin()
        #expect(await until { isAtStart(model) })
        #expect(model.problem == "No.")
        model.startOver()
        #expect(model.problem == nil)
    }

    @Test("cancelling a sign-in goes back at once, and its late answer changes nothing")
    func cancel() async throws {
        let model = try model { _ in
            try? await Task.sleep(for: .milliseconds(60))
            return "token"
        }
        _ = await model.saveClientID(Self.clientID)
        model.begin()
        model.startOver()
        #expect(isAtStart(model))
        try await Task.sleep(for: .milliseconds(120))
        #expect(isAtStart(model))
        #expect(model.problem == nil)
    }

    @Test("a client id gone from the Keychain is asked for again")
    func missingClient() async throws {
        defaults.set(true, forKey: "spotifyClientSaved")
        let model = try model()
        #expect(model.hasClientID)
        model.begin()
        #expect(await until { isAtStart(model) })
        #expect(!model.hasClientID)
    }

    @Test("what stays behind is listed in full, with where it is on Spotify")
    func leftBehind() async throws {
        let model = try model()
        _ = await model.saveClientID(Self.clientID)
        model.begin()
        #expect(await until { session(model)?.phase == .review && session(model)?.unsettledCount == 0 })
        let session = try #require(session(model))
        #expect(session.shows.map(SpotifyText.status) == ["Wren Audio", "No feed found"])
        #expect(
            SpotifyText.leftBehind(session, ImportSummary())
                == """
                Spotify Exclusive: no public feed (https://open.spotify.com/show/s2)
                Copper Hour: Gone: Not in the feed any more
                """)
    }

    @Test("the footer says what Import will do, in the right number")
    func plan() {
        #expect(SpotifyText.plan(shows: 0, episodes: 0) == "Nothing to import yet")
        #expect(SpotifyText.plan(shows: 1, episodes: 0) == "Follows 1 show")
        #expect(SpotifyText.plan(shows: 0, episodes: 1) == "Adds 1 episode")
        #expect(SpotifyText.plan(shows: 38, episodes: 118) == "Follows 38 shows and adds 118 episodes")
    }
}
