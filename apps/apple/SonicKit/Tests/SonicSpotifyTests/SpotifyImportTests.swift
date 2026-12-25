import Foundation
import SonicDirectory
import SonicLibrary
import SonicModel
import SwiftData
import Synchronization
import Testing

@testable import SonicSpotify

/// A small Spotify library, directory and set of feeds that cover each way a
/// review can go, as in tools/tests/spotify_fakes.py:
///
/// - Curious Minds: followed, found, and one of its two saved episodes is in its feed.
/// - Night Owls: followed; the directory only has "Night Owl Radio", too far from
///   the name to take unasked, though the owner knows it is the show.
/// - Spotify Exclusive: followed, nothing in the directory.
/// - Podnews: not followed, but an episode of it is saved.
private final class World: SpotifyLibrary, PodcastDirectory, FeedTransport {
    struct State {
        var spotifyError: SpotifyError?
        /// Answers to give before the usual ones, for any search.
        var directoryErrors: [DirectoryError] = []
        var searched: [String] = []
        var fetched: [String] = []
        var brokenFeeds: Set<String> = []
        var pauses: [Duration] = []
        /// Holds searches until it is false.
        var isDirectoryHeld = false
        /// Holds feeds until it is false.
        var areFeedsHeld = false
    }

    static let curious = SpotifyShow(id: "s-curious", name: "Curious Minds", publisher: "Example Media")
    static let night = SpotifyShow(id: "s-night", name: "Night Owls", publisher: "Owl Audio")
    static let exclusive = SpotifyShow(id: "s-exclusive", name: "Spotify Exclusive", publisher: "Spotify")
    static let podnews = SpotifyShow(id: "s-podnews", name: "Podnews", publisher: "Podnews LLC")

    static let curiousFeed = "https://feeds.example.com/cm.xml"
    static let owlFeed = "https://feeds.example.com/owl.xml"
    static let podnewsFeed = "https://podnews.example.net/rss"
    static let pastedFeed = "https://exclusive.example.org/feed"

    let state = Mutex(State())
    let container: ModelContainer

    init() throws {
        container = try ModelContainer.library(.inMemory)
    }

    func change(_ body: (inout State) -> Void) { state.withLock { body(&$0) } }

    @MainActor func start(_ options: SpotifyImport.Options = .init()) -> SpotifyImport {
        let session = SpotifyImport(
            spotify: self, directory: self, library: Library(container: container, transport: self), options: options
        ) { [self] pause in change { $0.pauses.append(pause) } }
        session.start()
        return session
    }

    func followedShows(found: @escaping @Sendable (Int) async -> Void) async throws -> [SpotifyShow] {
        if let error = state.withLock({ $0.spotifyError }) { throw error }
        await found(3)
        return [Self.curious, Self.night, Self.exclusive]
    }

    func savedEpisodes(found: @escaping @Sendable (Int) async -> Void) async throws -> [SpotifyEpisode] {
        func episode(_ id: String, _ name: String, _ day: Int, of show: SpotifyShow) -> SpotifyEpisode {
            SpotifyEpisode(id: id, name: name, releaseDate: Instant(year: 2026, month: 12, day: day), show: show)
        }
        return [
            episode("e-paperclip", "A short history of the paper clip", 4, of: Self.curious),
            episode("e-roundup", "Weekly roundup", 15, of: Self.podnews),
            episode("e-moths", "Moths at midnight", 10, of: Self.night),
            episode("e-talk", "Exclusive talk", 12, of: Self.exclusive),
            episode("e-old", "An old one", 1, of: Self.curious),
        ]
    }

    func search(_ terms: String) async throws(DirectoryError) -> [DirectoryShow] {
        while state.withLock({ $0.isDirectoryHeld }) { try? await Task.sleep(for: .milliseconds(2)) }
        let error = state.withLock { state in
            state.searched.append(terms)
            return state.directoryErrors.isEmpty ? nil : state.directoryErrors.removeFirst()
        }
        if let error { throw error }
        let owl = DirectoryShow(id: 30, feedURL: Self.owlFeed, title: "Night Owl Radio", author: "Owl Audio")
        switch terms {
        case "Curious Minds":
            return [
                DirectoryShow(id: 11, feedURL: "https://f.example.com/x", title: "Curious Minds", author: "Other"),
                DirectoryShow(id: 10, feedURL: Self.curiousFeed, title: "Curious Minds", author: "Example Media"),
            ]
        case "Night Owls":
            return [
                DirectoryShow(id: 31, feedURL: "https://f.example.com/y", title: "Owls of the Night Shift"), owl,
            ]
        case "Podnews": return [DirectoryShow(id: 20, feedURL: Self.podnewsFeed, title: "Podnews")]
        default: return []
        }
    }

    func lookup(_ id: Int64) async throws(DirectoryError) -> DirectoryShow? {
        id == 30 ? DirectoryShow(id: 30, feedURL: Self.owlFeed, title: "Night Owl Radio", author: "Owl Audio") : nil
    }

    func fetch(_ url: String, etag: String?, lastModified: String?) async throws(FeedFetchError) -> FetchResult {
        while state.withLock({ $0.areFeedsHeld }) { try? await Task.sleep(for: .milliseconds(2)) }
        let isBroken = state.withLock { state in
            state.fetched.append(url)
            return state.brokenFeeds.contains(url)
        }
        let feeds = [
            Self.curiousFeed: ("Curious Minds", "cm-212", "A short history of the paper clip", "04"),
            Self.owlFeed: ("Night Owl Radio", "owl-9", "Moths at Midnight!", "10"),
            Self.podnewsFeed: ("Podnews", "pn-1", "Weekly roundup", "15"),
            Self.pastedFeed: ("The Exclusive, Everywhere", "ex-3", "Exclusive talk", "12"),
        ]
        guard !isBroken, let (title, guid, episode, day) = feeds[url] else {
            throw FeedFetchError("the server answered 500")
        }
        let feed = """
            <rss version="2.0" xmlns:itunes="http://www.itunes.com/dtds/podcast-1.0.dtd"><channel><title>\(title)</title>\
            <item><guid>\(guid)</guid><title>\(episode)</title><pubDate>\(day) Dec 2026 05:00:00 GMT</pubDate>\
            <enclosure url="https://cdn.example.com/\(guid).mp3" type="audio/mpeg" length="1"/>\
            <itunes:duration>30:00</itunes:duration></item></channel></rss>
            """
        return .fetched(FetchedFeed(bytes: Array(feed.utf8), finalURL: url))
    }

    // MARK: - What reached the library

    func followed() throws -> Set<String> {
        Set(try ModelContext(container).fetch(FetchDescriptor<Show>()).map(\.feedURL))
    }

    func playlists() throws -> [Playlist] { try ModelContext(container).fetch(FetchDescriptor<Playlist>()) }

    func items() throws -> [PlaylistItem] {
        try ModelContext(container).fetch(FetchDescriptor<PlaylistItem>(sortBy: [SortDescriptor(\.position)]))
    }
}

@MainActor
@Suite("The Spotify import")
struct SpotifyImportTests {
    private func until(_ condition: () -> Bool) async -> Bool {
        for _ in 0..<1000 {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(3))
        }
        return condition()
    }

    /// A session whose feeds have all been looked for.
    private func reviewed(_ world: World, _ options: SpotifyImport.Options = .init()) async throws -> SpotifyImport {
        let session = world.start(options)
        try #require(await until { session.phase == .review && session.unsettledCount == 0 })
        return session
    }

    private func show(_ session: SpotifyImport, _ show: SpotifyShow) throws -> ImportShow {
        try #require(session.shows.first { $0.id == show.id })
    }

    @Test("close matches are taken, weak ones are kept to offer, and the rest say why")
    func review() async throws {
        let world = try World()
        let session = try await reviewed(world)
        #expect(session.shows.map(\.id) == ["s-curious", "s-night", "s-exclusive", "s-podnews"])
        #expect(session.shows.map(\.isFollowed) == [true, true, true, false])
        #expect(
            world.state.withLock { $0.searched } == ["Curious Minds", "Night Owls", "Spotify Exclusive", "Podnews"])

        // The publisher decides between two shows of one name.
        let curious = try show(session, World.curious)
        #expect(curious.feed?.url == World.curiousFeed)
        #expect(curious.feed?.source == .directory)
        #expect(!curious.needsLook)

        let night = try show(session, World.night)
        #expect(night.choice == .noneFound)
        #expect(night.needsLook)
        #expect(night.candidates.map(\.result.id) == [30, 31])
        #expect(try show(session, World.exclusive).candidates.isEmpty)

        let statuses = Dictionary(uniqueKeysWithValues: session.episodes.map { ($0.id, $0.status) })
        #expect(session.episodes.first?.match?.ref.guid == "cm-212")
        #expect(statuses["e-old"] == .unmatched(.notInFeed))
        #expect(statuses["e-moths"] == .unmatched(.noFeed))
        #expect(session.showsToFollow.map(\.id) == ["s-curious"])
        #expect(session.episodesToAdd.map(\.id) == ["e-paperclip", "e-roundup"])
        #expect(session.showsWithoutFeed.map(\.id) == ["s-night", "s-exclusive"])
        #expect(session.unmatchedEpisodes.count == 3)
        #expect(session.canImport)
        // Looking changes nothing in the library.
        #expect(try world.followed().isEmpty)
        #expect(try world.playlists().isEmpty)
    }

    @Test("picking a weak result uses it and finds its episodes; choosing none lets them go")
    func pick() async throws {
        let session = try await reviewed(try World())
        let night = try show(session, World.night)
        session.choose(night.candidates[0], for: night)
        #expect(session.unsettledCount == 1)
        #expect(!session.canImport)
        #expect(await until { night.isSettled })
        #expect(night.feed?.source == .picked)
        #expect(!night.needsLook)
        let match = try #require(night.episodes.first?.match)
        #expect(match.ref.guid == "owl-9")
        #expect(match.hasSameTitle)  // "Moths at Midnight!"

        session.chooseNone(for: night)
        #expect(night.choice == .noneWanted)
        #expect(!night.needsLook)
        #expect(night.episodes.first?.status == .unmatched(.noFeed))
    }

    @Test("a pasted feed is used when it can be read, and refused with the reason when not")
    func paste() async throws {
        let world = try World()
        let session = try await reviewed(world)
        let exclusive = try show(session, World.exclusive)
        #expect(await session.use(address: "https://exclusive.example.org/nothing", for: exclusive) != nil)
        #expect(await session.use(address: "two words", for: exclusive) == "That is not a web address.")
        #expect(exclusive.choice == .noneFound)

        #expect(await session.use(address: "exclusive.example.org/feed", for: exclusive) == nil)
        #expect(exclusive.feed?.source == .pasted)
        #expect(exclusive.feed?.title == "The Exclusive, Everywhere")
        #expect(await until { exclusive.isSettled })
        #expect(exclusive.episodes.first?.match?.ref.guid == "ex-3")
        // Read once, though it was both previewed and matched against.
        #expect(world.state.withLock { $0.fetched.count { $0 == World.pastedFeed } } == 1)
    }

    @Test("searching with other words offers results, and never changes the owner's choice")
    func searchAgain() async throws {
        let session = try await reviewed(try World())
        let curious = try show(session, World.curious)
        session.choose(curious.candidates[1], for: curious)
        await session.search("Podnews", for: curious)
        #expect(curious.candidates.map(\.result.id) == [20])
        #expect(curious.feed?.url == "https://f.example.com/x")

        // A show without a feed takes a close match from its new results.
        let podnews = try show(session, World.podnews)
        session.chooseNone(for: podnews)
        await session.search("Podnews", for: podnews)
        #expect(podnews.choice == .noneWanted)
    }

    @Test("a show of the same name by someone else is taken, and worth a look")
    func anotherPublisher() async throws {
        let session = try await reviewed(try World())
        let show = ImportShow(
            SpotifyShow(id: "x", name: "Curious Minds", publisher: "Hatstand Films"), isFollowed: true)
        await session.search("Curious Minds", for: show)
        #expect(show.feed?.hasSameTitle == true)
        #expect(show.feed?.isByAnother == true)
        #expect(show.needsLook)
        session.choose(show.candidates[0], for: show)
        #expect(!show.needsLook)  // The owner has looked.
    }

    @Test("one field takes other words, a feed address or an Apple Podcasts link")
    func find() async throws {
        let session = try await reviewed(try World())
        let exclusive = try show(session, World.exclusive)
        #expect(await session.find("  ", for: exclusive) == nil)
        #expect(await session.find("Night  Owls", for: exclusive) == nil)
        #expect(exclusive.candidates.map(\.result.id) == [31, 30])
        #expect(exclusive.choice == .noneFound)

        #expect(await session.find("https://podcasts.apple.com/us/podcast/night/id30", for: exclusive) == nil)
        #expect(exclusive.feed?.url == World.owlFeed)
        #expect(exclusive.feed?.source == .picked)
        #expect(exclusive.candidates.map(\.result.id) == [30, 31])  // Offered once.
        #expect(await session.find("https://podcasts.apple.com/us/podcast/x/id99", for: exclusive) != nil)
        #expect(await session.find("https://open.spotify.com/show/2mTUnDkuKUkhiueKcVWoP0", for: exclusive) != nil)
        #expect(exclusive.feed?.url == World.owlFeed)

        #expect(await session.find("exclusive.example.org/feed", for: exclusive) == nil)
        #expect(exclusive.feed?.source == .pasted)
    }

    @Test("an answer that comes after the owner chose changes only the results on offer")
    func lateAnswer() async throws {
        let world = try World()
        world.change { $0.isDirectoryHeld = true }
        let session = world.start()
        try #require(await until { session.phase == .review })
        let curious = try show(session, World.curious)
        #expect(await until { curious.search == .searching })
        #expect(await session.use(address: World.pastedFeed, for: curious) == nil)
        // Settled by the owner before its turn: it is not searched for at all.
        let podnews = try show(session, World.podnews)
        session.chooseNone(for: podnews)
        world.change { $0.isDirectoryHeld = false }
        #expect(await until { session.unsettledCount == 0 })
        #expect(curious.feed?.url == World.pastedFeed)
        #expect(curious.candidates.count == 2)
        #expect(!world.state.withLock { $0.searched.contains("Podnews") })
    }

    @Test("a pasted feed that is slow to read does not undo what the owner chose meanwhile")
    func latePaste() async throws {
        let world = try World()
        let session = try await reviewed(world)
        let exclusive = try show(session, World.exclusive)
        world.change { $0.areFeedsHeld = true }
        async let pasted = session.use(address: World.pastedFeed, for: exclusive)
        try await Task.sleep(for: .milliseconds(30))
        session.chooseNone(for: exclusive)
        world.change { $0.areFeedsHeld = false }
        #expect(await pasted == nil)
        #expect(exclusive.choice == .noneWanted)
    }

    @Test("importing follows the shows and makes one playlist, in Spotify's order, with every detail")
    func importing() async throws {
        let world = try World()
        let session = try await reviewed(world)
        session.playlistName = "  From Spotify "
        await session.importSelection()
        guard case .finished(let summary) = session.phase else { return #expect(Bool(false), "\(session.phase)") }
        #expect(summary.followed == 1)
        #expect(summary.failures.isEmpty)
        #expect(summary.playlist?.name == "From Spotify")
        #expect(summary.playlist?.episodeCount == 2)

        // Podnews is not followed on Spotify, so it is not followed here.
        #expect(try world.followed() == [World.curiousFeed])
        let playlist = try #require(try world.playlists().first)
        #expect(playlist.source == "spotify")
        #expect(playlist.playlistID == summary.playlist?.id)
        let items = try world.items()
        #expect(items.map(\.episodeGuid) == ["cm-212", "pn-1"])
        let podnews = try #require(items.last)
        #expect(podnews.title == "Weekly roundup")
        #expect(podnews.showTitle == "Podnews")
        #expect(podnews.feedURL == World.podnewsFeed)
        #expect(podnews.enclosureURL == "https://cdn.example.com/pn-1.mp3")
        #expect(podnews.durationSec == 1800)
        #expect(podnews.publishedAt == Instant(year: 2026, month: 12, day: 15, hour: 5)?.millisecondsSinceEpoch)
        // The playlist's episode and the followed show's are one episode.
        let shows = try ModelContext(world.container).fetch(FetchDescriptor<Show>())
        #expect(items.first?.showID == shows.first?.showID)
        // Saving on Spotify too: the owner follows it there, so it is not looked for.
        let known = try ModelContext(world.container).fetch(FetchDescriptor<SpotifySave>())
        #expect(known.map(\.spotifyID) == [World.curious.id])
        #expect(try await Library(container: world.container).unsentFollows(since: 0).isEmpty)
    }

    @Test("what the owner leaves out stays out; nothing left is nothing to import")
    func leavingOut() async throws {
        let world = try World()
        let session = try await reviewed(world)
        try show(session, World.curious).isIncluded = false
        session.episodes.first { $0.id == "e-roundup" }?.isIncluded = false
        #expect(session.showsToFollow.isEmpty)
        #expect(session.episodesToAdd.map(\.id) == ["e-paperclip"])
        session.playlistName = " "
        #expect(!session.canImport)  // The playlist needs a name.
        session.episodes[0].isIncluded = false
        #expect(!session.canImport)
        await session.importSelection()
        #expect(session.phase == .review)
        #expect(try world.playlists().isEmpty)
    }

    @Test("a show that cannot be followed is told, the rest go on, and it can be tried again")
    func failures() async throws {
        let world = try World()
        let session = try await reviewed(world)
        let night = try show(session, World.night)
        session.choose(night.candidates[0], for: night)
        #expect(await until { night.isSettled })
        world.change { $0.brokenFeeds = [World.owlFeed] }
        await session.importSelection()
        guard case .finished(let first) = session.phase else { return #expect(Bool(false), "\(session.phase)") }
        #expect(first.followed == 1)
        #expect(first.failures.map(\.show.name) == ["Night Owls"])
        #expect(first.failures.first?.reason.contains("500") == true)
        #expect(first.playlist?.episodeCount == 3)

        world.change { $0.brokenFeeds = [] }
        await session.retryFailures()
        guard case .finished(let second) = session.phase else { return #expect(Bool(false), "\(session.phase)") }
        #expect(second.followed == 2)
        #expect(second.failures.isEmpty)
        // Trying the show again makes no second playlist.
        #expect(try world.playlists().count == 1)
        #expect(second.playlist == first.playlist)
    }

    @Test("shows already in the library count as such; importing again makes another playlist")
    func again() async throws {
        let world = try World()
        try await reviewed(world).importSelection()
        let session = try await reviewed(world)
        await session.importSelection()
        guard case .finished(let summary) = session.phase else { return #expect(Bool(false), "\(session.phase)") }
        #expect(summary.followed == 0)
        #expect(summary.alreadyFollowed == 1)
        #expect(try world.playlists().count == 2)
    }

    @Test("a feed that cannot be read says so on its episodes")
    func unreadableFeed() async throws {
        let world = try World()
        world.change { $0.brokenFeeds = [World.podnewsFeed] }
        let session = try await reviewed(world)
        guard case .unmatched(.feedUnreadable(let reason)) = try show(session, World.podnews).episodes[0].status
        else { return #expect(Bool(false)) }
        #expect(reason.contains("500"))
    }

    @Test("a busy directory is waited out; one that stays busy, or no network, can be tried again")
    func directoryTrouble() async throws {
        let world = try World()
        world.change { $0.directoryErrors = [DirectoryError(.busy, "Busy."), DirectoryError(.busy, "Busy.")] }
        let session = try await reviewed(world)
        #expect(world.state.withLock { $0.pauses } == [.seconds(60), .seconds(60)])
        #expect(try show(session, World.curious).feed != nil)

        let offline = try World()
        offline.change { $0.directoryErrors = Array(repeating: DirectoryError(.offline, "You’re offline."), count: 4) }
        let second = try await reviewed(offline)
        #expect(second.failedSearches.count == 4)
        #expect(try show(second, World.curious).search == .failed("You’re offline."))
        #expect(!second.canImport)
        second.searchFailedAgain()
        #expect(await until { second.failedSearches.isEmpty && second.unsettledCount == 0 })
        #expect(try show(second, World.curious).feed?.url == World.curiousFeed)
        #expect(second.episodesToAdd.count == 2)
    }

    @Test("only the shows, or only the saved episodes")
    func options() async throws {
        let shows = try await reviewed(try World(), .init(episodes: false))
        #expect(shows.episodes.isEmpty)
        #expect(shows.shows.map(\.id) == ["s-curious", "s-night", "s-exclusive"])
        let episodes = try await reviewed(try World(), .init(shows: false))
        #expect(episodes.showsToFollow.isEmpty)
        #expect(!episodes.shows.contains { $0.isFollowed })
        #expect(episodes.episodesToAdd.count == 2)
        #expect(episodes.canImport)
    }

    @Test("a library that cannot be read is told, and can be read again")
    func spotifyTrouble() async throws {
        let world = try World()
        let error = SpotifyError(.busy, "Spotify is busy.")
        world.change { $0.spotifyError = error }
        let session = world.start()
        #expect(await until { session.phase == .failed(error) })
        world.change { $0.spotifyError = nil }
        session.start()
        #expect(await until { session.phase == .review && session.unsettledCount == 0 })
        #expect(session.shows.count == 4)
    }

    @Test("cancelling stops looking")
    func cancelling() async throws {
        let world = try World()
        world.change { $0.isDirectoryHeld = true }
        let session = world.start()
        try #require(await until { session.phase == .review })
        session.cancel()
        world.change { $0.isDirectoryHeld = false }
        try await Task.sleep(for: .milliseconds(50))
        #expect(world.state.withLock { $0.searched }.count <= 1)
        #expect(session.showsToFollow.isEmpty)
    }

    @Test("the playlist is named by the day, with English months of three letters")
    func playlistName() throws {
        var calendar = Calendar(identifier: .buddhist)
        calendar.timeZone = try #require(TimeZone(identifier: "UTC"))
        let day = try #require(Instant(year: 2026, month: 9, day: 5, hour: 12)).date
        #expect(SpotifyImport.playlistName(on: day, calendar: calendar) == "Spotify, 5 Sep 2026")
    }
}
