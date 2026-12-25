import Foundation
import SonicLibrary
import SonicModel
import SwiftData
import SwiftUI
import Synchronization
import Testing

@testable import Sonic
@testable import SonicSpotify

/// A Spotify that has "Copper Hour" with "Episode 1" and nothing else, and remembers what it was asked.
nonisolated final class SmallSpotifyServer: URLProtocol {
    static let asked = Mutex<[String]>([])

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        let url = request.url!
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String { query.first { $0.name == name }?.value ?? "" }
        let episode = "\"id\":\"e1\",\"name\":\"Episode 1\",\"release_date\":\"2026-12-18\""
        let answer =
            switch url.lastPathComponent {
            case "token": "{\"access_token\":\"t\",\"expires_in\":3600}"
            case "search" where value("type") == "episode":
                "{\"episodes\":{\"items\":[\(value("q").contains("Episode 1 ") ? "{\(episode)}" : "")]}}"
            case "search": "{\"shows\":{\"items\":[{\"id\":\"s1\",\"name\":\"Copper Hour\"}]}}"
            case "episodes": "{\"items\":[{\(episode)}]}"
            case "e1": "{\(episode),\"show\":{\"id\":\"s1\",\"name\":\"Copper Hour\"}}"
            default: ""
            }
        Self.asked.withLock { $0.append("\(request.httpMethod ?? "GET") \(url.lastPathComponent) \(value("uris"))") }
        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(answer.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    /// Saving to it, as after the owner turned it on.
    @MainActor
    static func saves(_ library: Library) async throws -> SpotifySaves {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [SmallSpotifyServer.self]
        let secrets = MemorySecrets()
        await secrets.write(Data("{\"clientID\":\"c\",\"refreshToken\":\"r\"}".utf8))
        let nowhere = URL(string: "https://accounts.example.com/token")!
        let access = SpotifyAccess(
            signIn: SpotifySignIn(configuration: configuration, authorizationURL: nowhere, tokenURL: nowhere) { _ in
                false
            }, secrets: secrets)
        let defaults = try #require(UserDefaults(suiteName: "sonic-spotify-saves-\(UUID().uuidString)"))
        defaults.set(Data("{\"since\":0,\"needsSignIn\":false}".utf8), forKey: "spotify.saves")
        return SpotifySaves(
            library: library, clients: .inMemory(), access: access,
            spotify: SpotifyClient(tokens: access, configuration: configuration) { _ in }, defaults: defaults)
    }
}

/// Saving on Spotify too, as the app does it; the sending itself is SonicKit's (`SpotifySavesTests`).
@MainActor
@Suite("Saving on Spotify in the app", .serialized)
struct SpotifySavesModelTests {
    private struct CopperHour: FeedTransport {
        func fetch(_ url: String, etag: String?, lastModified: String?) async throws(FeedFetchError) -> FetchResult {
            let items = (1...6).map {
                "<item><guid>\($0)</guid><title>Episode \($0)</title><pubDate>18 Dec 2026 05:00:00 GMT</pubDate></item>"
            }
            let feed = "<rss version=\"2.0\"><channel><title>Copper Hour</title>\(items.joined())</channel></rss>"
            return .fetched(FetchedFeed(bytes: Array(feed.utf8), finalURL: url))
        }
    }

    /// The app over a library that follows "Copper Hour", saving to `SmallSpotifyServer`.
    static func model() async throws -> (model: AppModel, showID: String) {
        let container = try ModelContainer.library(.inMemory)
        let library = Library(container: container, transport: CopperHour())
        let defaults = try #require(UserDefaults(suiteName: "sonic-spotify-app-\(UUID().uuidString)"))
        let model = AppModel(
            container: container, library: library, refresher: Refresher(library: library, defaults: defaults),
            search: .offline(library: library.search),
            player: .forTests(library, engine: SilentEngine(), defaults: defaults),
            downloads: Downloader(
                library: library, folder: try AppModel.temporaryDownloads(),
                settings: DownloadSettings(defaults: defaults)),
            sync: .offline(library), spotifySaves: try await SmallSpotifyServer.saves(library), isTestHost: true)
        SmallSpotifyServer.asked.withLock { $0 = [] }
        _ = await model.follow("https://a.example.com/feed")
        let showID = try #require(try ModelContext(container).fetch(FetchDescriptor<Show>()).first?.showID)
        return (model, showID)
    }

    private func until(_ condition: () throws -> Bool) async throws -> Bool {
        for _ in 0..<600 {
            if try condition() { return true }
            try await Task.sleep(for: .milliseconds(5))
        }
        return try condition()
    }

    @Test("following a show follows it on Spotify, whichever way it is followed")
    func follow() async throws {
        let (model, showID) = try await Self.model()
        let context = ModelContext(model.container)
        func told() throws -> String? { try context.fetch(FetchDescriptor<SpotifySave>()).first?.spotifyID }
        #expect(try await until { try told() == "s1" })
        #expect(SmallSpotifyServer.asked.withLock { $0 }.last == "PUT library spotify:show:s1")

        // From search's results, and from a file.
        await model.unfollow(showID)
        await model.spotifySaves.send()
        #expect(try told() == nil)
        await model.followFound("https://a.example.com/feed")
        #expect(try await until { try told() == "s1" })

        await model.unfollow(showID)
        await model.spotifySaves.send()
        let list = FileManager.default.temporaryDirectory.appending(path: "sonic-\(UUID().uuidString).opml")
        defer { try? FileManager.default.removeItem(at: list) }
        try Data("<opml version=\"2.0\"><body><outline xmlUrl=\"https://a.example.com/feed\"/></body></opml>".utf8)
            .write(to: list)
        await model.importOPML(from: list)
        #expect(try await until { try told() == "s1" })
    }

    @Test("Save sends the episode to Spotify, from its page and for a whole playlist")
    func save() async throws {
        let (model, showID) = try await Self.model()
        let context = ModelContext(model.container)
        func told(_ guid: String) throws -> SpotifySave? {
            try context.fetch(SpotifySave.withKey(EpisodeRef(showID: showID, guid: guid))).first
        }
        // The show goes first, from having been followed.
        #expect(try await until { try told("") != nil })
        model.setSaved(EpisodeRef(showID: showID, guid: "1"), true)
        #expect(try await until { try told("1")?.spotifyID == "e1" })
        #expect(SmallSpotifyServer.asked.withLock { $0 }.last == "PUT library spotify:episode:e1")

        let playlist = try await model.library.createPlaylist(
            named: "Commute", adding: [EpisodeRef(showID: showID, guid: "2")])
        model.savePlaylistEpisodes(playlist)
        #expect(try await until { try told("2") != nil })
        #expect(try told("2")?.spotifyID == nil, "Spotify does not have it")
    }

    @Test("the button says where an episode is saved, and Settings names what was not found")
    func words() {
        func record(_ id: String?) -> SpotifySave {
            SpotifySave(showID: "s", episodeGuid: "1", spotifyID: id, triedAt: 1)
        }
        #expect(SpotifySavesText.saved(nil) == "Saved. Click to remove it from Saved.")
        #expect(SpotifySavesText.saved(record("e1")).hasPrefix("Saved, on Spotify too."))
        #expect(SpotifySavesText.saved(record(nil)).hasPrefix("Saved. Spotify does not seem to have it."))
        #expect(SpotifySavesText.missing(["One", nil]) == "One\nUntitled")
        #expect(SpotifySavesText.missing(["One", "Two", "Three", "Four", "Five"]) == "One\nTwo\nThree\nand 2 more")
        #expect(SpotifySavesText.sent(episodes: 2, shows: 1) == "2 episodes, 1 show")
        #expect(SpotifySavesText.sent(episodes: 0, shows: 3) == "3 shows")
        #expect(SpotifySavesText.sent(episodes: 0, shows: 0) == "Nothing yet")
        #expect(SpotifySavesText.about(hasClientID: false).contains("client ID"))
    }

    @Test("Settings’ tab stays small with much to say")
    func height() async throws {
        let (model, showID) = try await Self.model()
        try await model.library.record(
            (1...6).map { SpotifySaveResult(ref: EpisodeRef(showID: showID, guid: "\($0)"), spotifyID: nil) })
        let page = NSHostingController(
            rootView: SettingsPage(tab: .spotify).environment(model).modelContainer(model.container))
        #expect(page.view.fittingSize.height < 520)
    }
}
