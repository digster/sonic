import Foundation
import SonicSignIn
import SonicSync
import SonicWebTestSupport
import Synchronization
import Testing

@testable import SonicSpotify

@Suite("Reading the Spotify library")
struct SpotifyClientTests {
    private func shows(_ count: Int) -> [JSONObject] {
        (1...count).map { FakeSpotify.show("s\($0)", "Show \($0)") }
    }

    @Test("every page is read, in order, and the count is told as it grows")
    func pages() async throws {
        let spotify = FakeSpotify()
        spotify.setShows(shows(5))
        let counts = Mutex<[Int]>([])
        let read = try await spotify.client().followedShows { count in counts.withLock { $0.append(count) } }
        #expect(read.map(\.id) == ["s1", "s2", "s3", "s4", "s5"])
        #expect(counts.withLock { $0 } == [2, 4, 5])
        let first = try #require(spotify.requests.first)
        #expect(first.url.absoluteString == "https://api.spotify.com/v1/me/shows?limit=50&offset=0")
        #expect(first.headers["Authorization"] == "Bearer spotify-token")
        #expect(first.headers["User-Agent"]?.hasPrefix("Sonic/") == true)
    }

    @Test("an item that comes again on the next page counts once")
    func moved() async throws {
        let spotify = FakeSpotify()
        spotify.setShows([shows(2)[0], shows(2)[1], shows(2)[1]])
        #expect(try await spotify.client().followedShows { _ in }.map(\.id) == ["s1", "s2"])
    }

    @Test("saved episodes come with their shows")
    func episodes() async throws {
        let spotify = FakeSpotify()
        let show = FakeSpotify.show("s1", "Copper Hour")
        spotify.setEpisodes([FakeSpotify.episode("e1", "The bell", "2026-12-18", of: show)])
        let episode = try #require(try await spotify.client().savedEpisodes { _ in }.first)
        #expect(episode.name == "The bell")
        #expect(episode.releaseDate?.canonical == "2026-12-18T00:00:00.000Z")
        #expect(episode.show.name == "Copper Hour")
    }

    @Test("a busy Spotify is asked again after the wait it names, or after 2, 4, 8 seconds")
    func busy() async throws {
        let spotify = FakeSpotify()
        spotify.setShows(shows(1))
        spotify.queue(FakeAnswer(status: 429, headers: ["Retry-After": "7"]))
        spotify.queue(FakeAnswer(status: 503))
        #expect(try await spotify.client().followedShows { _ in }.count == 1)
        #expect(spotify.waits == [.seconds(7), .seconds(4)])
    }

    @Test("a wait too long to sit through, and a Spotify that stays busy, are told to the owner")
    func tooBusy() async throws {
        let quota = FakeSpotify()
        quota.queue(FakeAnswer(status: 429, headers: ["Retry-After": "7200"]))
        let error = await #expect(throws: SpotifyError.self) { try await quota.client().followedShows { _ in } }
        #expect(error?.kind == .busy)
        #expect(quota.waits.isEmpty)

        let down = FakeSpotify()
        for _ in 1...5 { down.queue(FakeAnswer(status: 500)) }
        let other = await #expect(throws: SpotifyError.self) { try await down.client().savedEpisodes { _ in } }
        #expect(other?.kind == .busy)
        #expect(down.requests.count == 5)
    }

    @Test(
        "refusals say what the owner can do",
        arguments: [
            (401, SpotifyError.Kind.signIn, "Sign in again"), (403, .refused, "Premium"), (404, .failed, "404"),
            (302, .failed, "302"),
        ])
    func refusals(status: Int, kind: SpotifyError.Kind, hint: String) async throws {
        let spotify = FakeSpotify()
        spotify.queue(FakeAnswer(status: status))
        let error = await #expect(throws: SpotifyError.self) { try await spotify.client().followedShows { _ in } }
        #expect(error?.kind == kind)
        #expect(error?.message.contains(hint) == true)
        #expect(spotify.requests.count == 1)
    }

    @Test("the token never follows a next page off Spotify's API")
    func nextElsewhere() async throws {
        let spotify = FakeSpotify()
        spotify.queue(
            .json(JSONObject([("items", .array([])), ("next", .string("https://api.spotify.com.example.com/v1/me"))])))
        let error = await #expect(throws: SpotifyError.self) { try await spotify.client().followedShows { _ in } }
        #expect(error?.kind == .unreadable)
        #expect(spotify.requests.count == 1)
    }
}

@Suite("Signing in to Spotify")
struct SpotifySignInTests {
    @Test("the owner agrees: a token, asked for with PKCE and the one scope")
    func agrees() async throws {
        let spotify = FakeSpotify()
        #expect(try await spotify.signIn().token(clientID: FakeSpotify.clientID) == FakeSpotify.token)
        let page = spotify.page
        #expect(page["client_id"] == FakeSpotify.clientID)
        #expect(page["scope"] == "user-library-read")
        #expect(page["code_challenge_method"] == "S256")
        #expect(page["response_type"] == "code")
        // The registered path on this Mac, on whatever port was free.
        let back = try #require(page["redirect_uri"].flatMap { URL(string: $0) })
        #expect(back.host() == "127.0.0.1")
        #expect(back.path() == URL(string: SpotifySignIn.registeredRedirectURI)?.path())
    }

    @Test("the owner declines, or Spotify refuses the code: the reason is said")
    func declines() async throws {
        let declined = await #expect(throws: SpotifyError.self) {
            try await FakeSpotify(.declines).signIn().token(clientID: FakeSpotify.clientID)
        }
        #expect(declined == SpotifyError(.signIn, "Sonic was not given access to your Spotify library."))

        let spotify = FakeSpotify()
        spotify.queue(FakeSpotify.refusal("invalid_client"))
        let refused = await #expect(throws: SpotifyError.self) {
            try await spotify.signIn().token(clientID: FakeSpotify.clientID)
        }
        #expect(refused?.message.contains("client ID") == true)
    }

    @Test("a sign-in without the library's scope is no use")
    func scope() async throws {
        let spotify = FakeSpotify()
        spotify.grant(scope: "user-read-email")
        let error = await #expect(throws: SpotifyError.self) {
            try await spotify.signIn().token(clientID: FakeSpotify.clientID)
        }
        #expect(error?.kind == .signIn)
    }

    @Test("the client id is kept, and a Keychain that refuses says why")
    func clientStore() async throws {
        let secrets = MemorySecretStore()
        let store = SpotifyClientStore(secrets: secrets)
        #expect(try await store.read() == nil)
        try await store.save(FakeSpotify.clientID)
        #expect(try await SpotifyClientStore(secrets: secrets).read() == FakeSpotify.clientID)
        secrets.fail(with: KeychainError("No."))
        await #expect(throws: SpotifyError(.failed, "No.")) { try await store.read() }
    }

    @Test("cancelling stops the wait")
    func cancel() async throws {
        let signIn = FakeSpotify(.neverAnswers).signIn()
        let task = Task { try await signIn.token(clientID: FakeSpotify.clientID) }
        try await Task.sleep(for: .milliseconds(50))
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
    }

    @Test(
        "client ids: 32 letters and digits, whatever is around them",
        arguments: [
            (" 0123456789abcdef0123456789ABCDEF\n", "0123456789abcdef0123456789ABCDEF" as String?),
            ("0123456789abcdef0123456789abcde", nil), ("0123456789abcdef-123456789abcdef", nil), ("", nil),
            ("https://developer.spotify.com/12", nil), ("é123456789abcdef0123456789abcde", nil),
        ])
    func clientIDs(text: String, id: String?) {
        #expect(SpotifyClientID.cleaned(text) == id)
    }
}
