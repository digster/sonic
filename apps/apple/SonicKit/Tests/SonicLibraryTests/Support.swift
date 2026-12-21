import Foundation
import SonicModel
import SwiftData
import Synchronization

@testable import SonicLibrary

/// A feed transport that answers from a script: queued answers for an address
/// are served in order, then the last one served repeats. It remembers what was asked.
final class FakeTransport: FeedTransport {
    typealias Answer = Result<FetchResult, FeedFetchError>

    struct Request: Equatable {
        let url: String
        let etag: String?
        let lastModified: String?
    }

    private struct State {
        var queued: [String: [Answer]] = [:]
        var lastServed: [String: Answer] = [:]
        var requests: [Request] = []
    }

    private let state = Mutex(State())

    /// Queues answers for `url`, after any already queued.
    func answer(_ url: String, _ answers: Answer...) {
        state.withLock { $0.queued[url, default: []].append(contentsOf: answers) }
    }

    /// Serves `bytes` (with optional validators) at `url`.
    func serve(_ url: String, _ bytes: [UInt8], etag: String? = nil) {
        answer(url, .success(.fetched(FetchedFeed(bytes: bytes, finalURL: url, etag: etag))))
    }

    var requests: [Request] { state.withLock { $0.requests } }

    func fetch(_ url: String, etag: String?, lastModified: String?) async throws(FeedFetchError) -> FetchResult {
        let answer: Answer = state.withLock { state in
            state.requests.append(Request(url: url, etag: etag, lastModified: lastModified))
            if var queue = state.queued[url], !queue.isEmpty {
                let next = queue.removeFirst()
                state.queued[url] = queue
                state.lastServed[url] = next
                return next
            }
            return state.lastServed[url] ?? .failure(FeedFetchError("the server answered 404"))
        }
        return try answer.get()
    }
}

/// A clock the test sets, starting on 19 December 2026 at noon UTC.
final class TestClock: ChangeClock {
    static let start = Instant(year: 2026, month: 12, day: 19, hour: 12)!

    private let current = Mutex(TestClock.start)

    func now() -> Instant { current.withLock { $0 } }

    func advance(days: Int64 = 0, minutes: Int64 = 0) {
        current.withLock { $0 = $0.adding(milliseconds: (days * 1440 + minutes) * 60_000) }
    }
}

/// An in-memory library with a scripted network and a test clock.
struct Fixture {
    let container: ModelContainer
    let transport = FakeTransport()
    let clock = TestClock()
    let library: Library

    init(downloadFolder: DownloadFolder? = nil) throws {
        container = try ModelContainer.library(.inMemory)
        library = Library(container: container, transport: transport, clock: clock, downloadFolder: downloadFolder)
    }

    /// Reads with a fresh context, so it sees exactly what the store saved.
    func read<T>(_ body: (ModelContext) throws -> T) rethrows -> T {
        try body(ModelContext(container))
    }

    /// Writes rows the library has no method for yet (a finished download, say).
    func write(_ body: (ModelContext) throws -> Void) throws {
        let context = ModelContext(container)
        try body(context)
        try context.save()
    }

    func shows() throws -> [Show] {
        try read { try $0.fetch(FetchDescriptor<Show>(sortBy: [SortDescriptor(\.subscribedAt)])) }
    }

    func show(_ id: String) throws -> Show? {
        try read { context in
            try context.fetch(FetchDescriptor<Show>(predicate: #Predicate { $0.showID == id })).first
        }
    }

    func episodes(_ showID: String) throws -> [Episode] {
        try read { context in
            try context.fetch(
                FetchDescriptor<Episode>(
                    predicate: #Predicate { $0.showID == showID }, sortBy: [SortDescriptor(\.guid)]))
        }
    }

    func removals() throws -> [Removal] {
        try read { try $0.fetch(FetchDescriptor<Removal>()) }
    }

    func progress() throws -> [ListeningProgress] {
        try read { try $0.fetch(FetchDescriptor<ListeningProgress>()) }
    }
}

/// One item of a test feed.
struct Item {
    var key: String
    /// Days before the test clock's start; nil for an undated item.
    var daysAgo: Int?
    var title: String?

    init(_ key: String, daysAgo: Int? = 1, title: String? = nil) {
        self.key = key
        self.daysAgo = daysAgo
        self.title = title
    }
}

/// A small RSS feed. Dates count back from the test clock's start.
func rss(
    title: String = "Copper Hour", newFeedURL: String? = nil, items: [Item], audioHost: String = "cdn.example.com"
) -> [UInt8] {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.timeZone = TimeZone(identifier: "UTC")
    formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss Z"
    let start = TestClock.start.date
    let body = items.map { item in
        let date = item.daysAgo.map { formatter.string(from: start.addingTimeInterval(-Double($0) * 86_400)) }
        return """
            <item><guid isPermaLink="false">\(item.key)</guid><title>\(item.title ?? "Episode \(item.key)")</title>\
            \(date.map { "<pubDate>\($0)</pubDate>" } ?? "")\
            <enclosure url="https://\(audioHost)/\(item.key).mp3" type="audio/mpeg" length="1000"/>\
            <itunes:duration>45:00</itunes:duration><description>Notes for \(item.key)</description></item>
            """
    }.joined()
    let moved = newFeedURL.map { "<itunes:new-feed-url>\($0)</itunes:new-feed-url>" } ?? ""
    return Array(
        """
        <?xml version="1.0" encoding="UTF-8"?>
        <rss version="2.0" xmlns:itunes="http://www.itunes.com/dtds/podcast-1.0.dtd"><channel>\
        <title>\(title)</title><itunes:author>Wren Audio</itunes:author>\(moved)\(body)</channel></rss>
        """.utf8)
}
