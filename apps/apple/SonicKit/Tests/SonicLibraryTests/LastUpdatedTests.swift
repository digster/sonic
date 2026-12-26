import Foundation
import SonicModel
import Synchronization
import Testing

@testable import SonicLibrary

/// What "recently updated" goes by. The same cases as the phone's `LastUpdatedTest`.
@Suite("What was updated last")
struct LastUpdatedTests {
    let fixture: Fixture
    private let feed = "https://a.example.com/feed"
    private let start = TestClock.start.millisecondsSinceEpoch
    private let day: Int64 = 86_400_000

    init() throws { fixture = try Fixture() }

    /// Follows the feed at `url`, which has `items`, and returns the show's id.
    private func follow(_ url: String, _ items: [Item]) async throws -> String {
        let known = Set(try fixture.shows().map(\.showID))
        fixture.transport.serve(url, rss(items: items))
        _ = await fixture.library.follow(url)
        return try #require(try fixture.shows().map(\.showID).first { !known.contains($0) })
    }

    @Test("a show was updated when the latest episode in its feed came out")
    func latest() async throws {
        #expect(await fixture.library.lastUpdated().isEmpty)
        // Not in the order they came out in, as some feeds have them.
        let a = try await follow(feed, [Item("1", daysAgo: 9), Item("3", daysAgo: 2), Item("2", daysAgo: 5)])
        let b = try await follow("https://b.example.com/feed", [Item("1", daysAgo: 4)])
        #expect(await fixture.library.lastUpdated() == [a: start - 2 * day, b: start - 4 * day])
    }

    @Test("an episode without a date counts from when it was first seen, and a show without episodes has none")
    func undated() async throws {
        let undated = try await follow(feed, [Item("1", daysAgo: nil), Item("2", daysAgo: 5)])
        _ = try await follow("https://b.example.com/feed", [])
        #expect(await fixture.library.lastUpdated() == [undated: start])
    }

    @Test("an episode that left its feed does not count")
    func gone() async throws {
        let show = try await follow(feed, [Item("2", daysAgo: 1), Item("1", daysAgo: 5)])
        fixture.transport.serve(feed, rss(items: [Item("1", daysAgo: 5)]))
        _ = await fixture.library.refresh(show)
        #expect(await fixture.library.lastUpdated() == [show: start - 5 * day])
    }

    @Test("a new episode is announced; a check that finds none, a saved place and a folder are not")
    func bell() async throws {
        let show = try await follow(feed, [Item("1", daysAgo: 5)])
        // The first place is linked to its episode, which changes that too.
        let ref = EpisodeRef(showID: show, guid: "1")
        try await fixture.library.saveProgress(ref, positionSec: 45, durationSec: 600, played: false)
        let rings = Mutex(0)
        fixture.library.onEpisodesChange { rings.withLock { $0 += 1 } }
        _ = await fixture.library.refresh(show)
        try await fixture.library.saveProgress(ref, positionSec: 60, durationSec: 600, played: false)
        try await fixture.library.move([show], toFolder: "News")
        #expect(rings.withLock { $0 } == 0)
        fixture.transport.serve(feed, rss(items: [Item("2"), Item("1", daysAgo: 5)]))
        _ = await fixture.library.refresh(show)
        #expect(rings.withLock { $0 } == 1)
    }
}
