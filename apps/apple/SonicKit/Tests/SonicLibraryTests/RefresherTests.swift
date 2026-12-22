import Foundation
import SwiftData
import Synchronization
import Testing

@testable import SonicLibrary

/// A transport that holds every answer until the test lets it go, so a check
/// can be caught while it runs.
private final class HeldTransport: FeedTransport {
    private let inner: FakeTransport
    private let released = Mutex(false)

    init(_ inner: FakeTransport) {
        self.inner = inner
    }

    func release() {
        released.withLock { $0 = true }
    }

    func fetch(_ url: String, etag: String?, lastModified: String?) async throws(FeedFetchError) -> FetchResult {
        while !released.withLock({ $0 }) {
            try? await Task.sleep(for: .milliseconds(5))
        }
        return try await inner.fetch(url, etag: etag, lastModified: lastModified)
    }
}

/// A `Date` the test moves.
private final class TestNow: Sendable {
    private let current = Mutex(Date(timeIntervalSince1970: 1_797_700_000))

    var date: Date { current.withLock { $0 } }

    func advance(minutes: Double) {
        current.withLock { $0 = $0.addingTimeInterval(minutes * 60) }
    }
}

@MainActor
@Suite("Refresher")
struct RefresherTests {
    let defaults: UserDefaults
    let suite = "sonic-tests-\(UUID().uuidString)"

    init() throws {
        defaults = try #require(UserDefaults(suiteName: suite))
    }

    private func refresher(_ fixture: Fixture, now: TestNow = TestNow()) -> Refresher {
        Refresher(library: fixture.library, defaults: defaults, now: { now.date })
    }

    @Test("one check runs at a time; asking during a check does nothing")
    func singleCheck() async throws {
        let fake = FakeTransport()
        let held = HeldTransport(fake)
        let container = try ModelContainer.library(.inMemory)
        let library = Library(container: container, transport: held, clock: TestClock())
        fake.serve("https://a.example.com/feed", rss(items: [Item("a")]))
        held.release()
        _ = await library.follow("https://a.example.com/feed")
        let blocked = HeldTransport(fake)
        let refresher = Refresher(
            library: Library(container: container, transport: blocked, clock: TestClock()), defaults: defaults)

        let first = Task { await refresher.refreshAll() }
        while !refresher.isRefreshing { await Task.yield() }
        #expect(await refresher.refreshAll() == nil)
        blocked.release()
        let results = await first.value
        #expect(results?.count == 1)
        #expect(!refresher.isRefreshing)
        #expect(refresher.lastCheck != nil)
    }

    @Test("the last check is remembered, and opening the app checks again only when it is stale")
    func staleness() async throws {
        let fixture = try Fixture()
        fixture.transport.serve("https://a.example.com/feed", rss(items: [Item("a")]))
        _ = await fixture.library.follow("https://a.example.com/feed")
        let now = TestNow()

        let first = refresher(fixture, now: now)
        await first.refreshIfStale()  // never checked: checks
        #expect(fixture.transport.requests.count == 2)
        #expect(first.lastCheck == now.date)

        now.advance(minutes: 10)
        let second = refresher(fixture, now: now)  // as after a restart
        #expect(second.lastCheck == first.lastCheck)
        await second.refreshIfStale()
        #expect(fixture.transport.requests.count == 2)

        now.advance(minutes: 21)
        await second.refreshIfStale()
        #expect(fixture.transport.requests.count == 3)
        defaults.removePersistentDomain(forName: suite)
    }

    @Test("the interval is every 5 hours until changed, and the change is kept")
    func interval() throws {
        let fixture = try Fixture()
        let refresher = refresher(fixture)
        #expect(refresher.interval == .hours5)
        refresher.setInterval(.minutes30)
        #expect(self.refresher(fixture).interval == .minutes30)
        defaults.set(7, forKey: "refresh.intervalMinutes")  // not an offered interval
        #expect(self.refresher(fixture).interval == .hours5)
        #expect(RefreshInterval.manual.seconds == nil)
        #expect(RefreshInterval.day1.seconds == 86_400)
        defaults.removePersistentDomain(forName: suite)
    }

    @Test("a check counts the shows that failed")
    func failures() async throws {
        let fixture = try Fixture()
        fixture.transport.serve("https://a.example.com/feed", rss(items: [Item("a")]))
        fixture.transport.serve("https://b.example.com/feed", rss(items: [Item("a")]))
        _ = await fixture.library.follow("https://a.example.com/feed")
        _ = await fixture.library.follow("https://b.example.com/feed")
        fixture.transport.answer("https://b.example.com/feed", .failure(FeedFetchError("the server answered 500")))

        let refresher = refresher(fixture)
        await refresher.refreshAll()
        #expect(refresher.lastFailures == 1)
        defaults.removePersistentDomain(forName: suite)
    }

    @Test("the first check with a library that keeps more of a feed reads them all whole, once")
    func readsWholeOnce() async throws {
        let fixture = try Fixture()
        let url = "https://feeds.example.com/a.xml"
        fixture.transport.serve(url, rss(items: [Item("a-1")]), etag: "1")
        _ = await fixture.library.follow(url)
        let refresher = refresher(fixture)
        await refresher.refreshAll()
        await refresher.refreshAll()
        // Following asks with nothing; the first check does again, the next with the server's own mark.
        #expect(fixture.transport.requests.map(\.etag) == [nil, nil, "1"])
        // Another start of the app does not begin again.
        await self.refresher(fixture).refreshAll()
        #expect(fixture.transport.requests.last?.etag == "1")
    }
}
