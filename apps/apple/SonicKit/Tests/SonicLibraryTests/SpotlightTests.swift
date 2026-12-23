import Foundation
import SonicModel
import Testing

@testable import SonicLibrary

/// An index that a test looks into, and can lose or break as the Mac's might.
private actor FakeSpotlight: SpotlightStore {
    private(set) var shows: [String: SpotlightShow] = [:]
    private(set) var calls: [String] = []
    private var kept: String?
    private var failsNext = false

    func mark() -> String? { kept }
    func setMark(_ mark: String) { kept = mark }

    func replace(_ show: SpotlightShow) throws {
        if failsNext {
            failsNext = false
            throw CancellationError()
        }
        calls.append("replace \(show.name)")
        shows[show.showID] = show
    }

    func remove(showIDs: [String]) {
        calls.append("remove \(showIDs.count)")
        for id in showIDs { shows[id] = nil }
    }

    func removeAll() {
        calls.append("remove all")
        shows = [:]
        kept = nil
    }

    func forgetEverything() {
        shows = [:]
        kept = nil
    }

    func failNext() { failsNext = true }

    func takeCalls() -> [String] {
        defer { calls = [] }
        return calls
    }

    var titles: [String] { shows.values.flatMap { $0.episodes.map(\.title) }.sorted() }
}

/// What Spotlight is told of the library, and when.
@Suite("Spotlight")
struct SpotlightTests {
    private let fixture: Fixture
    private let spotlight = FakeSpotlight()
    private let suite = "sonic-tests-\(UUID().uuidString)"
    private let bread = "https://a.example.com/feed"
    private let lathe = "https://b.example.com/feed"

    init() async throws {
        fixture = try Fixture()
        fixture.transport.serve(bread, rss(title: "Our Daily Bread", items: [Item("rye", title: "Rye bread")]))
        fixture.transport.serve(lathe, rss(title: "The Slow Lathe", items: [Item("oak", title: "Oak")]))
        _ = await fixture.library.follow(bread)
        _ = await fixture.library.follow(lathe)
    }

    /// As at a launch: only the index and the defaults remember anything.
    private func indexer(quiet: Duration = .zero) -> SpotlightIndexer {
        fixture.library.spotlightIndexer(
            store: spotlight, suite: suite, quiet: quiet)
    }

    private func showID(_ url: String) async throws -> String {
        guard case .alreadyFollowed(let id) = await fixture.library.follow(url) else { throw CancellationError() }
        return id
    }

    @Test("an identifier leads back to its item, whatever is in an episode's key")
    func identifiers() {
        for item in [SpotlightItem.show("ab-1"), .episode(EpisodeRef(showID: "ab-1", guid: "https://x.example/?a:b"))] {
            #expect(SpotlightItem(identifier: item.identifier) == item)
        }
        for other in ["", "show", "episode:a", "playlist:a", "show:a:b"] {
            #expect(SpotlightItem(identifier: other) == nil, "\(other)")
        }
    }

    @Test("everything is told once, and after that only the shows that changed")
    func onlyChanges() async throws {
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
        await indexer().update()
        #expect(await spotlight.titles == ["Oak", "Rye bread"])
        _ = await spotlight.takeCalls()

        await indexer().update()
        #expect(await spotlight.takeCalls() == [])

        fixture.transport.serve(
            bread,
            rss(
                title: "Our Daily Bread",
                items: [Item("new", title: "Sourdough"), Item("rye", title: "Rye bread")]))
        _ = await fixture.library.refresh(try await showID(bread))
        await indexer().update()
        #expect(await spotlight.takeCalls() == ["replace Our Daily Bread"])
        #expect(await spotlight.titles == ["Oak", "Rye bread", "Sourdough"])

        try await fixture.library.unfollow(try await showID(lathe))
        await indexer().update()
        #expect(await spotlight.takeCalls() == ["remove 1"])
        #expect(await spotlight.titles == ["Rye bread", "Sourdough"])
    }

    @Test("an index the Mac threw away is filled again")
    func lostIndex() async throws {
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
        await indexer().update()
        await spotlight.forgetEverything()
        await indexer().update()
        #expect(await spotlight.titles == ["Oak", "Rye bread"])
    }

    @Test("what failed is told the next time")
    func failure() async throws {
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
        let indexer = indexer()
        await spotlight.failNext()
        await indexer.update()
        #expect(await spotlight.mark() == nil)
        await indexer.update()
        #expect(await spotlight.titles == ["Oak", "Rye bread"])
    }

    @Test("once running, it follows the library by itself")
    func follows() async throws {
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
        let indexer = indexer(quiet: .milliseconds(10))
        let task = Task { await indexer.run() }
        defer { task.cancel() }
        fixture.transport.serve(
            "https://c.example.com/feed", rss(title: "Copper Hour", items: [Item("c", title: "Tin")]))
        _ = await fixture.library.follow("https://c.example.com/feed")
        for _ in 0..<500 where await !spotlight.titles.contains("Tin") { try await Task.sleep(for: .milliseconds(10)) }
        #expect(await spotlight.titles == ["Oak", "Rye bread", "Tin"])
    }

    @Test("a digest tells apart what only looks alike when run together")
    func digests() {
        func digest(_ name: String, _ author: String?, _ titles: [String]) -> String {
            SpotlightShow(
                showID: "a", name: name, author: author,
                episodes: titles.map { .init(guid: "g", title: $0, publishedAt: nil, durationSec: nil) }
            ).digest
        }
        let all = [
            digest("ab", "c", []), digest("a", "bc", []), digest("", "", []), digest("", nil, []),
            digest("ab", "c", ["x"]), digest("ab", "c", ["y"]),
        ]
        #expect(Set(all).count == all.count)
        #expect(digest("ab", "c", ["x"]) == digest("ab", "c", ["x"]))
    }
}
