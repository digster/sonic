import Foundation
import SonicLibrary
import SonicModel
import SonicSignIn
import SonicSync
import SonicWebTestSupport
import SwiftData
import Synchronization
import Testing

@testable import SonicSpotify

/// Saving and following in Sonic does so on Spotify: the real sign-in, client and library, with a Spotify
/// of the test's own.
@MainActor
@Suite("Saving episodes on Spotify")
struct SpotifySavesTests {
    /// Time moves when the test says so.
    private final class Clock: ChangeClock {
        private let time = Mutex(Instant(year: 2026, month: 12, day: 24)!)
        func now() -> Instant { time.withLock { $0 } }
        func advance(days: Int64) { time.withLock { $0 = $0.adding(milliseconds: days * 86_400_000) } }
    }

    /// The feed of "Copper Hour": three episodes, of which Spotify has the first two.
    private struct CopperHour: FeedTransport {
        func fetch(_ url: String, etag: String?, lastModified: String?) async throws(FeedFetchError) -> FetchResult {
            let items = [("bell", "The bell", "18"), ("rivers", "Two rivers", "11"), ("old", "An old one", "04")].map {
                """
                <item><guid>\($0)</guid><title>\($1)</title><pubDate>\($2) Dec 2026 05:00:00 GMT</pubDate>\
                <enclosure url="https://cdn.example.com/\($0).mp3"/></item>
                """
            }
            let feed = "<rss version=\"2.0\"><channel><title>Copper Hour</title>\(items.joined())</channel></rss>"
            return .fetched(FetchedFeed(bytes: Array(feed.utf8), finalURL: url))
        }
    }

    private static let copper = FakeSpotify.show("s1", "Copper Hour")
    private static let bell = FakeSpotify.episode("e-bell", "The bell", "2026-12-18", of: copper)
    private static let rivers = FakeSpotify.episode("e-rivers", "Two rivers", "2026-12-11", of: copper)

    private let spotify = FakeSpotify()
    private let clock = Clock()
    private let library: Library
    private let container: ModelContainer
    private let secrets = MemorySecretStore()
    private let clients = SpotifyClientStore.inMemory()
    private let defaults: UserDefaults
    /// The waits before trying again; each lasts until the test lets it end.
    private let pauses = Pauses()
    private let showID: String

    private final class Pauses: Sendable {
        private let state = Mutex<(waits: [Duration], waiting: [CheckedContinuation<Void, Never>])>(([], []))
        var waits: [Duration] { state.withLock { $0.waits } }
        func pause(_ wait: Duration) async {
            await withCheckedContinuation { continuation in
                state.withLock {
                    $0.waits.append(wait)
                    $0.waiting.append(continuation)
                }
            }
        }
        func end() {
            state.withLock { state in
                defer { state.waiting = [] }; return state.waiting
            }.forEach { $0.resume() }
        }
    }

    init() async throws {
        container = try ModelContainer.library(.inMemory)
        library = Library(container: container, transport: CopperHour(), clock: clock)
        defaults = try #require(UserDefaults(suiteName: "sonic-spotify-saves-\(UUID().uuidString)"))
        guard case .followed(let id, _) = await library.follow("https://feeds.example.com/copper") else {
            throw CancellationError()
        }
        showID = id
        // Followed before Spotify was to hear of it.
        clock.advance(days: 1)
        try await clients.save(FakeSpotify.clientID)
        spotify.publish([Self.bell, Self.rivers])
    }

    private func makeSaves() -> SpotifySaves {
        let access = SpotifyAccess(signIn: spotify.signIn(), secrets: secrets)
        return SpotifySaves(
            library: library, clients: clients, access: access, spotify: spotify.client(tokens: access),
            defaults: defaults, sleep: { [pauses] in await pauses.pause($0) })
    }

    /// Saves, turned on, with the owner's consent.
    private func turnedOn() async throws -> SpotifySaves {
        let saves = makeSaves()
        saves.turnOn()
        #expect(await until { saves.isOn && !saves.isSigningIn && !saves.isSending })
        // Episodes saved together are stamped a millisecond apart, backwards from now.
        clock.advance(days: 1)
        return saves
    }

    private func until(_ condition: () -> Bool) async -> Bool {
        for _ in 0..<600 {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(5))
        }
        return condition()
    }

    /// Unfollows "Copper Hour" and follows it again, as something new.
    private func followAgain() async throws {
        try await library.unfollow(showID)
        _ = await library.follow("https://feeds.example.com/copper")
    }

    private func ref(_ guid: String) -> EpisodeRef { EpisodeRef(showID: showID, guid: guid) }

    /// What the library has written down of an episode: nil when it was not looked for,
    /// and the inner value nil when it was not found.
    private func record(_ guid: String) throws -> String?? {
        try ModelContext(container).fetch(SpotifySave.withKey(ref(guid))).first.map(\.spotifyID)
    }

    // MARK: - Turning it on

    @Test("turning it on asks for saving only, and sends what is saved from then on, once")
    func fromNowOn() async throws {
        try await library.setSaved(ref("rivers"), true)
        clock.advance(days: 1)
        let saves = try await turnedOn()
        #expect(spotify.page["scope"] == "user-library-modify")
        #expect(spotify.asked.isEmpty, "nothing was saved since")

        try await library.setSaved(ref("bell"), true)
        await saves.send()
        #expect(spotify.saved == ["spotify:episode:e-bell"])
        #expect(try record("bell") == "e-bell")
        #expect(saves.problem == nil)
        // The search, the episode with its show, the saving; then nothing more to ask.
        #expect(spotify.asked.map(\.method) == ["GET", "GET", "PUT"])
        await saves.send()
        #expect(spotify.asked.count == 3)
    }

    @Test("the owner declines: it stays off and says why, and cancelling says nothing")
    func declines() async throws {
        for (owner, problem) in [
            (FakeSpotify.Owner.declines, "Sonic was not given access to your Spotify library." as String?),
            (.neverAnswers, nil),
        ] {
            let access = SpotifyAccess(signIn: FakeSpotify(owner).signIn(), secrets: secrets)
            let saves = SpotifySaves(
                library: library, clients: clients, access: access, spotify: spotify.client(tokens: access),
                defaults: defaults)
            saves.turnOn()
            #expect(saves.isSigningIn)
            if problem == nil {
                try await Task.sleep(for: .milliseconds(50))
                saves.cancelSignIn()
            }
            #expect(await until { !saves.isSigningIn })
            #expect(!saves.isOn)
            #expect(saves.problem == problem)
            #expect(secrets.stored == nil)
        }
    }

    @Test("turning it off forgets the sign-in and what was sent, and sends no more")
    func turnOff() async throws {
        let saves = try await turnedOn()
        try await library.setSaved(ref("bell"), true)
        await saves.send()
        #expect(secrets.stored != nil)
        await saves.turnOff()
        #expect(!saves.isOn)
        #expect(secrets.stored == nil)
        #expect(try record("bell") == nil)
        try await library.setSaved(ref("rivers"), true)
        await saves.send()
        #expect(spotify.saved == ["spotify:episode:e-bell"], "and what is on Spotify stays there")
    }

    @Test("the setting and the sign-in outlive the app")
    func relaunch() async throws {
        _ = try await turnedOn()
        try await library.setSaved(ref("bell"), true)
        let next = makeSaves()
        #expect(next.isOn)
        await next.send()
        #expect(spotify.saved == ["spotify:episode:e-bell"])
    }

    // MARK: - Finding the episode

    @Test("an episode of the same name in another show is not taken for it")
    func otherShow() async throws {
        let other = FakeSpotify()
        other.publish([
            FakeSpotify.episode("e-other", "The bell", "2026-12-18", of: FakeSpotify.show("s9", "Iron Minutes"))
        ])
        let save = UnsentSave(
            ref: ref("bell"), title: "The bell", showTitle: "Copper Hour",
            publishedAt: Instant(year: 2026, month: 12, day: 18))
        #expect(try await other.client().find(save) == nil)
        other.publish([Self.bell])
        #expect(try await other.client().find(save) == "e-bell")
    }

    @Test("a new episode that the search does not know yet is found in its show's list")
    func newEpisode() async throws {
        let fresh = FakeSpotify()
        fresh.publish([Self.bell], inSearch: false)
        let save = UnsentSave(
            ref: ref("bell"), title: "The bell", showTitle: "Copper Hour",
            publishedAt: Instant(year: 2026, month: 12, day: 18))
        #expect(try await fresh.client().find(save) == "e-bell")
        #expect(fresh.asked.count <= 4)
    }

    @Test("a title is searched as words: its colon is no filter, and one without end is cut")
    func query() async throws {
        let long = "Year: 2020 \"in\" review " + String(repeating: "x", count: 400)
        let save = UnsentSave(ref: ref("bell"), title: long, showTitle: "Copper Hour", publishedAt: nil)
        #expect(try await spotify.client().find(save) == nil)
        let asked = try #require(spotify.asked.first?.query("q"))
        #expect(asked.hasPrefix("Year  2020  in  review"))
        #expect(asked.count == 250)
    }

    @Test("Spotify's episodes are ranked by the import's rules, the other way round")
    func ranking() {
        func listed(_ id: String, _ name: String, _ day: Int?) -> ListedEpisode {
            ListedEpisode(id: id, name: name, releaseDate: day.map { Instant(year: 2026, month: 12, day: $0)! })
        }
        let date = Instant(year: 2026, month: 12, day: 18)
        func ranked(_ title: String, _ date: Instant?, _ episodes: ListedEpisode...) -> [String] {
            Matching.ranked(episodes, title: title, publishedAt: date).map(\.id)
        }
        // An exact title before a near one, then the nearer day; another number is another episode.
        #expect(
            ranked(
                "The long way home, part 2", date, listed("near", "The long way home, part 2!?", 18),
                listed("far", "The long way home part 2", 22), listed("typo", "The long way hme, part 2", 18),
                listed("other", "The long way home, part 3", 18)) == ["near", "far", "typo"])
        #expect(ranked("The bell", date, listed("late", "The bell", 28)).isEmpty)
        #expect(ranked("The bell", date, listed("undated", "The bell", nil)).isEmpty)
        // Without the feed's date only one can be it.
        #expect(ranked("Trailer", nil, listed("a", "Trailer", 1)) == ["a"])
        #expect(ranked("Trailer", nil, listed("a", "Trailer", 1), listed("b", "Trailer", 9)).isEmpty)
        #expect(ranked("", date, listed("a", "", 18)).isEmpty)
    }

    @Test("what Spotify does not have is looked for again a day later, for a week")
    func notThere() async throws {
        let saves = try await turnedOn()
        try await library.setSaved(ref("old"), true)
        await saves.send()
        #expect(try record("old") == .some(nil))
        #expect(saves.problem == nil)
        let asked = spotify.asked.count
        await saves.send()
        #expect(spotify.asked.count == asked)

        clock.advance(days: 1)
        spotify.publish([FakeSpotify.episode("e-old", "An old one", "2026-12-04", of: Self.copper)])
        await saves.send()
        #expect(spotify.saved == ["spotify:episode:e-old"])

        try await library.setSaved(ref("old"), false)
        await saves.send()  // forgets it
        try await library.setSaved(ref("old"), true)
        clock.advance(days: 8)
        #expect(try await library.unsentSaves(since: 0).map(\.ref) == [ref("old")], "never looked for yet")
        try await library.record([SpotifySaveResult(ref: ref("old"), spotifyID: nil)])
        clock.advance(days: 1)
        #expect(try await library.unsentSaves(since: 0).isEmpty, "a week after it was saved it is let be")
    }

    // MARK: - Saving and unsaving

    @Test("an episode taken out of Saved stays on Spotify; saved again, it is sent again")
    func unsave() async throws {
        let saves = try await turnedOn()
        try await library.setSaved(ref("bell"), true)
        await saves.send()
        try await library.setSaved(ref("bell"), false)
        await saves.send()
        #expect(!spotify.asked.contains { $0.method == "DELETE" })
        #expect(try record("bell") == nil)
        try await library.setSaved(ref("bell"), true)
        await saves.send()
        #expect(spotify.saved == ["spotify:episode:e-bell", "spotify:episode:e-bell"])
    }

    @Test("episodes saved together are saved there in one request, also when one comes during it")
    func together() async throws {
        let saves = try await turnedOn()
        try await library.setSaved([ref("bell"), ref("rivers")], true)
        async let first: Void = saves.send()
        async let second: Void = saves.send()
        _ = await (first, second)
        #expect(Set(spotify.saved) == ["spotify:episode:e-bell", "spotify:episode:e-rivers"])
        #expect(spotify.asked.filter { $0.method == "PUT" }.count == 1)
    }

    // MARK: - Following

    @Test("a show followed here is followed there, once, and stays when it is unfollowed here")
    func follow() async throws {
        let saves = try await turnedOn()
        await saves.send()
        #expect(spotify.asked.isEmpty, "it was followed before")
        try await followAgain()
        await saves.send()
        #expect(spotify.saved == ["spotify:show:s1"])
        // The search, the show's episodes, the following.
        #expect(spotify.asked.map(\.method) == ["GET", "GET", "PUT"])
        #expect(try record("") == "s1")
        await saves.send()
        #expect(spotify.asked.count == 3)

        try await library.unfollow(showID)
        await saves.send()
        #expect(spotify.asked.count == 3, "nothing is asked, let alone removed")
    }

    @Test("a show of the same name with other episodes is not taken for it")
    func namesake() async throws {
        let follow = UnsentFollow(
            showID: showID, title: "Copper Hour",
            newest: [.init(title: "The bell", publishedAt: Instant(year: 2026, month: 12, day: 18))])
        let other = FakeSpotify()
        // First in the search, by its id.
        other.publish([FakeSpotify.episode("e0", "Smelting", "2026-12-18", of: FakeSpotify.show("s0", "Copper Hour"))])
        #expect(try await other.client().find(follow) == nil)
        other.publish([Self.bell])
        #expect(try await other.client().find(follow) == "s1")
        // Nor one with the episode under quite another name.
        let renamed = UnsentFollow(showID: showID, title: "Iron Copper Weekly", newest: follow.newest)
        #expect(try await other.client().find(renamed) == nil)
    }

    @Test("episodes and shows go in one request, the episodes looked up first")
    func mixed() async throws {
        let saves = try await turnedOn()
        try await followAgain()
        try await library.setSaved(ref("bell"), true)
        await saves.send()
        #expect(spotify.saved == ["spotify:episode:e-bell", "spotify:show:s1"])
        #expect(spotify.asked.filter { $0.method == "PUT" }.count == 1)
    }

    // MARK: - Failures

    @Test("offline: no complaint, and it goes when Sonic is online again")
    func offline() async throws {
        let saves = try await turnedOn()
        spotify.setOffline(true)
        try await library.setSaved(ref("bell"), true)
        await saves.send()
        #expect(saves.problem == nil)
        #expect(try record("bell") == nil)
        #expect(await until { pauses.waits == [.seconds(300)] })
        spotify.setOffline(false)
        pauses.end()
        #expect(await until { !spotify.saved.isEmpty })
    }

    @Test("a spent quota: what was found is saved, and nothing more is asked before Spotify's time")
    func quota() async throws {
        let saves = try await turnedOn()
        try await library.setSaved([ref("bell"), ref("rivers")], true)
        let spent = JSONObject([
            ("error", .object(JSONObject([("status", .number(.of(429))), ("reason", .string("QUOTA_EXCEEDED"))])))
        ])
        var refusal = FakeAnswer.json(spent, status: 429)
        // Short enough to sit through, were it not a quota.
        refusal.headers["Retry-After"] = "30"
        spotify.queue(refusal)
        await saves.send()
        #expect(spotify.asked.count == 1)
        #expect(spotify.waits.isEmpty)
        #expect(saves.problem?.contains("busy") == true)
        await saves.send()
        #expect(spotify.asked.count == 1, "not before its time")
        #expect(await until { pauses.waits.count == 1 })
        pauses.end()
        #expect(await until { spotify.saved.count == 2 })
        #expect(await until { saves.problem == nil })

        // Hours, when Spotify says hours.
        try await library.setSaved(ref("old"), true)
        refusal.headers["Retry-After"] = "7200"
        spotify.queue(refusal)
        await saves.send()
        #expect(await until { pauses.waits.last == .seconds(7200) })
        #expect(saves.problem?.contains("2 hours") == true)
        await saves.turnOff()
        pauses.end()
    }

    @Test("an answer that stops halfway loses none of those before it")
    func halfway() async throws {
        let saves = try await turnedOn()
        try await library.setSaved([ref("bell"), ref("rivers")], true)
        // The first of the two takes a search and an episode; then Spotify fails for good.
        let first = try #require(try await library.unsentSaves(since: 0).first)
        let good = try await spotify.client().find(first)
        let asked = spotify.asked.count
        spotify.breakAfter(2, FakeAnswer(status: 418))
        await saves.send()
        #expect(spotify.saved == ["spotify:episode:\(good ?? "")"])
        #expect(spotify.asked.count == asked + 4)
        #expect(saves.problem?.contains("418") == true)
        pauses.end()
    }

    // MARK: - The sign-in

    @Test("a token that has ended is renewed, and the next refresh token kept each time")
    func renewal() async throws {
        spotify.setTokenLifetime(seconds: 0)
        let saves = try await turnedOn()
        try await library.setSaved(ref("bell"), true)
        await saves.send()
        #expect(spotify.saved == ["spotify:episode:e-bell"])
        // Another start of the app: only the last refresh token works.
        try await library.setSaved(ref("rivers"), true)
        let next = makeSaves()
        await next.send()
        #expect(spotify.saved.count == 2)
        #expect(!next.needsSignIn)
    }

    @Test("a token refused before its time is renewed once, and the request repeated")
    func refusedToken() async throws {
        let saves = try await turnedOn()
        spotify.endTokens()
        try await library.setSaved(ref("bell"), true)
        await saves.send()
        #expect(spotify.saved == ["spotify:episode:e-bell"])
        #expect(!saves.needsSignIn)
    }

    @Test("a sign-in that has ended asks for the owner, and what was saved meanwhile goes after it")
    func lapsed() async throws {
        let saves = try await turnedOn()
        spotify.endSignIn()
        try await library.setSaved(ref("bell"), true)
        await saves.send()
        #expect(saves.isOn)
        #expect(saves.needsSignIn)
        #expect(saves.problem?.contains("Sign in again") == true)
        #expect(pauses.waits.isEmpty, "waiting would not help")
        let seen = spotify.requests.count
        await saves.send()
        #expect(spotify.requests.count == seen)
        #expect(makeSaves().needsSignIn, "also after a restart")

        clock.advance(days: 2)
        saves.turnOn()
        #expect(await until { !spotify.saved.isEmpty })
        #expect(!saves.needsSignIn)
        #expect(saves.problem == nil)
    }

    @Test("a Keychain that refuses is told of, and is no reason to sign in again")
    func keychain() async throws {
        _ = try await turnedOn()
        try await library.setSaved(ref("bell"), true)
        secrets.fail(with: KeychainError("macOS did not let Sonic use its Keychain item."))
        let next = makeSaves()
        await next.send()
        #expect(next.problem?.contains("Keychain") == true)
        #expect(!next.needsSignIn)
        secrets.fail(with: nil)
        #expect(await until { pauses.waits.count == 1 })
        pauses.end()
        #expect(await until { !spotify.saved.isEmpty })
    }
}
