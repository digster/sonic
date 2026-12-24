import Foundation
import SonicLibrary
import SonicModel
import SwiftData
import Synchronization

@testable import SonicPlayback

/// An engine that plays nothing: it records what the player asked, and the
/// test sends the events a real engine would.
@MainActor
final class FakeEngine: PlayerEngine {
    enum Call: Equatable {
        case load(URL, startAt: Double)
        case play(rate: Double)
        case pause
        case seek(Double)
        case setRate(Double)
        case unload
    }

    var onEvent: (@MainActor (EngineEvent) -> Void)?
    private(set) var calls: [Call] = []
    private(set) var volume: Float = 1
    private(set) var sound = SoundSettings()
    var currentTime: Double = 0

    var playsFiles = true
    var rates = Speed.range

    func load(_ episode: PlayableEpisode, startAt: Double) {
        calls.append(.load(episode.audioURL, startAt: startAt))
        currentTime = startAt
    }

    func play(rate: Double) { calls.append(.play(rate: rate)) }
    func pause() { calls.append(.pause) }

    func seek(to seconds: Double) {
        calls.append(.seek(seconds))
        currentTime = seconds
    }

    func setRate(_ rate: Double) { calls.append(.setRate(rate)) }
    func setVolume(_ volume: Float) { self.volume = volume }
    func setSound(_ sound: SoundSettings) { self.sound = sound }
    func unload() { calls.append(.unload) }

    /// Sends an event as the real engine would.
    func send(_ event: EngineEvent) {
        if case .time(let seconds) = event { currentTime = seconds }
        onEvent?(event)
    }

    /// Plays from now: the engine reports sound.
    func soundStarts() { send(.status(playing: true, buffering: false)) }

    /// Stops: the engine reports silence.
    func soundStops() { send(.status(playing: false, buffering: false)) }

    func clearCalls() { calls = [] }
}

/// A clock the test moves, starting on 21 December 2026 at noon UTC.
final class TestClock: ChangeClock {
    static let start = Instant(year: 2026, month: 12, day: 21, hour: 12)!

    private let current = Mutex(TestClock.start)
    private let delay = Mutex<Duration?>(nil)

    func now() -> Instant {
        // The library asks for the time before each write, away from the main thread.
        if !Thread.isMainThread, let delay = delay.withLock({ $0 }) {
            Thread.sleep(forTimeInterval: Double(delay.components.attoseconds) / 1e18)
        }
        return current.withLock { $0 }
    }

    /// Makes the library slow to write, as on a busy Mac.
    func slowWrites(by delay: Duration) { self.delay.withLock { $0 = delay } }

    func advance(seconds: Double) {
        current.withLock { $0 = $0.adding(milliseconds: Int64(seconds * 1000)) }
    }
}

/// Serves the test feed at its address and files the test sets at theirs;
/// anything else is a 404. It counts the requests.
final class Routes: FeedTransport {
    private struct State {
        var files: [String: [UInt8]] = [:]
        var requests: [String] = []
    }

    private let state = Mutex(State())

    func serve(_ url: String, _ bytes: [UInt8]) {
        state.withLock { $0.files[url] = bytes }
    }

    func requests(to url: String) -> Int {
        state.withLock { $0.requests.filter { $0 == url }.count }
    }

    func fetch(_ url: String, etag: String?, lastModified: String?) async throws(FeedFetchError) -> FetchResult {
        let bytes = state.withLock { state in
            state.requests.append(url)
            return state.files[url]
        }
        guard let bytes else { throw FeedFetchError("the server answered 404") }
        return .fetched(FetchedFeed(bytes: bytes, finalURL: url))
    }
}

/// A followed show with three episodes (a, b, c), an in-memory library, a fake
/// engine, a test clock and settings of the test's own.
@MainActor
struct Rig {
    static let feedURL = "https://feeds.example.com/copper"
    static let showID = PodcastID.of(feedURL: feedURL).value

    let container: ModelContainer
    let library: Library
    let routes = Routes()
    let engine = FakeEngine()
    let clock = TestClock()
    let defaults: UserDefaults
    let player: Player

    init(downloadFolder: DownloadFolder? = nil) async throws {
        container = try ModelContainer.library(.inMemory)
        routes.serve(Self.feedURL, Self.feed())
        library = Library(container: container, transport: routes, clock: clock, downloadFolder: downloadFolder)
        defaults = UserDefaults(suiteName: "sonic-playback-\(UUID().uuidString)")!
        player = Player(
            library: library, engine: engine, settings: PlaybackSettings(defaults: defaults), clock: clock,
            defaults: defaults)
        _ = await library.follow(Self.feedURL)
    }

    static func ref(_ guid: String) -> EpisodeRef { EpisodeRef(showID: showID, guid: guid) }

    static func audio(_ guid: String) -> URL { URL(string: "https://cdn.example.com/\(guid).mp3")! }

    /// Reads with a fresh context, so it sees exactly what the store saved.
    func read<T>(_ body: (ModelContext) throws -> T) rethrows -> T {
        try body(ModelContext(container))
    }

    func progress(_ guid: String) throws -> ListeningProgress? {
        let showID = Self.showID
        return try read { context in
            try context.fetch(
                FetchDescriptor<ListeningProgress>(
                    predicate: #Predicate { $0.showID == showID && $0.episodeGuid == guid })
            ).first
        }
    }

    func history() throws -> [HistoryEntry] {
        try read { try $0.fetch(FetchDescriptor<HistoryEntry>(sortBy: [SortDescriptor(\.startedAt)])) }
    }

    func write(_ body: (ModelContext) throws -> Void) throws {
        let context = ModelContext(container)
        try body(context)
        try context.save()
    }

    /// Lets the player's background steps and writes finish.
    func settle() async {
        await player.flush()
    }

    /// Episode a's chapters file (served only when a test sets it).
    static let chaptersURL = "https://cdn.example.com/a-chapters.json"

    /// A feed of three 45-minute episodes; a names a chapters file.
    static func feed() -> [UInt8] {
        let items = ["a", "b", "c"].map { key in
            let chapters =
                key == "a" ? "<podcast:chapters url=\"\(chaptersURL)\" type=\"application/json+chapters\"/>" : ""
            return """
                <item><guid isPermaLink="false">\(key)</guid><title>Episode \(key)</title>\
                <enclosure url="https://cdn.example.com/\(key).mp3" type="audio/mpeg" length="1000"/>\
                <itunes:duration>45:00</itunes:duration>\(chapters)</item>
                """
        }.joined()
        return Array(
            """
            <?xml version="1.0" encoding="UTF-8"?>
            <rss version="2.0" xmlns:itunes="http://www.itunes.com/dtds/podcast-1.0.dtd" \
            xmlns:podcast="https://podcastindex.org/namespace/1.0"><channel>\
            <title>Copper Hour</title>\(items)</channel></rss>
            """.utf8)
    }

    /// A podcast:chapters file with chapters at 0, 60 and 300 seconds.
    static func chaptersFile() -> [UInt8] {
        Array(
            """
            {"version": "1.2.0", "chapters": [
              {"startTime": 0, "title": "Cold open"},
              {"startTime": 60, "title": "Why bridges hum"},
              {"startTime": 300.5, "title": "Letters", "url": "https://example.com/letters"}
            ]}
            """.utf8)
    }
}
