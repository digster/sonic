import Foundation
import SonicFeed
import SonicModel
import SonicTestSupport
import SwiftData
import Testing

@testable import SonicLibrary

/// The library's rules, as the phone's `LibraryRepositoryTest` checks them, on
/// an in-memory store with a scripted network.
@Suite("Library")
struct LibraryTests {
    let feedURL = "https://feeds.example.com/copper"

    @Test("following stores the show and every episode, stamped with the time")
    func follow() async throws {
        let fixture = try Fixture()
        fixture.transport.serve(feedURL, rss(items: [Item("a", daysAgo: 1), Item("b", daysAgo: 8)]), etag: "\"v1\"")

        let result = await fixture.library.follow("feeds.example.com/copper")

        let id = PodcastID.of(feedURL: feedURL).value
        #expect(result == .followed(showID: id, title: "Copper Hour"))
        let show = try #require(try fixture.show(id))
        #expect(show.feedURL == feedURL)
        #expect(show.author == "Wren Audio")
        #expect(show.subscribedAt == TestClock.start.millisecondsSinceEpoch)
        #expect(show.changedAt == show.subscribedAt)
        #expect(show.etag == "\"v1\"")
        let episodes = try fixture.episodes(id)
        #expect(episodes.map(\.guid) == ["a", "b"])
        #expect(episodes.allSatisfy { $0.inFeed && $0.firstSeenAt == TestClock.start.millisecondsSinceEpoch })
        #expect(episodes[0].durationSec == 2700)
        #expect(episodes[0].listedAt == episodes[0].publishedAt)
        #expect(episodes[0].show?.showID == id)
    }

    @Test("following twice is refused, and a page that is not a feed fails")
    func followRefusals() async throws {
        let fixture = try Fixture()
        fixture.transport.serve(feedURL, rss(items: [Item("a")]))
        fixture.transport.serve("https://example.com/page", Array("<html><body>hi</body></html>".utf8))

        _ = await fixture.library.follow(feedURL)
        #expect(await fixture.library.follow(feedURL) == .alreadyFollowed(showID: PodcastID.of(feedURL: feedURL).value))
        #expect(await fixture.library.follow("https://example.com/page") == .failed("That page is not a podcast feed."))
        #expect(await fixture.library.follow("two words") == .failed("That is not a web address."))
        #expect(
            await fixture.library.follow("https://example.com/missing")
                == .failed("Could not download the feed: the server answered 404"))
        #expect(try fixture.shows().count == 1)
    }

    @Test("a feed that moved for good is followed at its new address")
    func followMovedFeed() async throws {
        let fixture = try Fixture()
        let moved = FetchedFeed(
            bytes: rss(items: [Item("a")]), finalURL: "https://new.example.com/feed", movedPermanently: true)
        fixture.transport.answer(feedURL, .success(.fetched(moved)))

        guard case .followed(let id, _) = await fixture.library.follow(feedURL) else {
            Issue.record("not followed")
            return
        }
        #expect(try fixture.show(id)?.feedURL == "https://new.example.com/feed")
        #expect(id == PodcastID.of(feedURL: "https://new.example.com/feed").value)
    }

    @Test("a preview reads the show and its episodes, newest first, and stores nothing")
    func preview() async throws {
        let fixture = try Fixture()
        fixture.transport.serve(
            feedURL, rss(items: [Item("old", daysAgo: 9), Item("undated", daysAgo: nil), Item("new", daysAgo: 1)]))

        guard case .preview(let preview) = await fixture.library.preview("feed://feeds.example.com/copper") else {
            Issue.record("no preview")
            return
        }
        #expect(preview.showID == PodcastID.of(feedURL: feedURL).value)
        #expect(preview.feedURL == feedURL)
        #expect(preview.title == "Copper Hour")
        #expect(preview.author == "Wren Audio")
        #expect(preview.episodes.map(\.id) == ["new", "old", "undated"])
        #expect(preview.episodes[0].durationSec == 2700)
        #expect(try fixture.shows().isEmpty)
    }

    @Test("a preview of a moved feed gives the new address; one that fails says why")
    func previewMovedAndFailing() async throws {
        let fixture = try Fixture()
        let moved = FetchedFeed(
            bytes: rss(items: [Item("a")]), finalURL: "https://new.example.com/feed", movedPermanently: true)
        fixture.transport.answer(feedURL, .success(.fetched(moved)))
        fixture.transport.serve("https://example.com/page", Array("<html><body>hi</body></html>".utf8))

        guard case .preview(let preview) = await fixture.library.preview(feedURL) else {
            Issue.record("no preview")
            return
        }
        #expect(preview.feedURL == "https://new.example.com/feed")
        #expect(
            await fixture.library.preview("https://example.com/page") == .failed("That page is not a podcast feed."))
        #expect(await fixture.library.preview("ftp://example.com") == .failed("That is not a web address."))
    }

    @Test("unfollowing leaves a removal marker and keeps progress; following again clears it and relinks")
    func unfollow() async throws {
        let fixture = try Fixture()
        fixture.transport.serve(feedURL, rss(items: [Item("a"), Item("b")]))
        guard case .followed(let id, _) = await fixture.library.follow(feedURL) else {
            Issue.record("not followed")
            return
        }
        try await fixture.library.setProgress(
            showID: id, episodeGuid: "a", positionSec: 600, durationSec: 2700, played: false)
        #expect(try fixture.progress().first?.episode?.guid == "a")

        fixture.clock.advance(minutes: 5)
        try await fixture.library.unfollow(id)

        #expect(try fixture.show(id) == nil)
        #expect(try fixture.episodes(id).isEmpty)
        let marker = try #require(try fixture.removals().first)
        #expect(marker.kind == "subscriptions" && marker.key1 == id && marker.key2.isEmpty)
        #expect(marker.removedAt == TestClock.start.adding(milliseconds: 300_000).millisecondsSinceEpoch)
        let kept = try #require(try fixture.progress().first)
        #expect(kept.positionSec == 600 && kept.episode == nil)

        _ = await fixture.library.follow(feedURL)
        #expect(try fixture.removals().isEmpty)
        #expect(try fixture.progress().first?.episode?.guid == "a")
    }

    @Test("progress is linked to its episode, and saving the same state again changes nothing")
    func progress() async throws {
        let fixture = try Fixture()
        // Progress first (as Drive would bring it), then the show.
        let id = PodcastID.of(feedURL: feedURL).value
        try await fixture.library.setProgress(
            showID: id, episodeGuid: "b", positionSec: 30, durationSec: nil, played: false)
        #expect(try fixture.progress().first?.episode == nil)

        fixture.transport.serve(feedURL, rss(items: [Item("a"), Item("b")]))
        _ = await fixture.library.follow(feedURL)
        #expect(try fixture.progress().first?.episode?.guid == "b")
        #expect(
            try fixture.episodes(id).first { $0.guid == "b" }?.state == .inProgress(positionSec: 30, durationSec: 2700))

        let stamped = try #require(try fixture.progress().first?.changedAt)
        fixture.clock.advance(minutes: 1)
        try await fixture.library.setProgress(
            showID: id, episodeGuid: "b", positionSec: 30, durationSec: nil, played: false)
        #expect(try fixture.progress().first?.changedAt == stamped)

        try await fixture.library.setProgress(
            showID: id, episodeGuid: "b", positionSec: 2700, durationSec: 2700, played: true)
        let played = try #require(try fixture.progress().first)
        #expect(played.played && played.changedAt > stamped)
    }

    @Test("a refresh keeps first-seen times, lists new episodes newest first and marks dropped ones")
    func refresh() async throws {
        let fixture = try Fixture()
        fixture.transport.serve(feedURL, rss(items: [Item("a", daysAgo: 3), Item("b", daysAgo: 4)]))
        guard case .followed(let id, _) = await fixture.library.follow(feedURL) else {
            Issue.record("not followed")
            return
        }
        let followedAt = TestClock.start.millisecondsSinceEpoch

        fixture.clock.advance(days: 1)
        fixture.transport.serve(
            feedURL,
            rss(items: [
                Item("undated", daysAgo: nil), Item("c", daysAgo: 1), Item("d", daysAgo: 0), Item("a", daysAgo: 3),
            ]))
        let result = await fixture.library.refresh(id)

        #expect(result == RefreshResult(showID: id, newGuids: ["d", "c", "undated"]))
        let episodes = Dictionary(uniqueKeysWithValues: try fixture.episodes(id).map { ($0.guid, $0) })
        #expect(episodes["a"]?.firstSeenAt == followedAt)
        #expect(episodes["c"]?.firstSeenAt == fixture.clock.now().millisecondsSinceEpoch)
        #expect(episodes["b"]?.inFeed == false)
        #expect(episodes["a"]?.inFeed == true)
        #expect(episodes["undated"]?.listedAt == fixture.clock.now().millisecondsSinceEpoch)
        // A refresh is not a change of the subscription.
        #expect(try fixture.show(id)?.changedAt == followedAt)
        #expect(try fixture.show(id)?.lastRefreshAt == fixture.clock.now().millisecondsSinceEpoch)
    }

    @Test("a refresh asks conditionally; an unchanged or broken feed changes nothing")
    func unchangedAndBroken() async throws {
        let fixture = try Fixture()
        fixture.transport.serve(feedURL, rss(items: [Item("a")]), etag: "\"v1\"")
        guard case .followed(let id, _) = await fixture.library.follow(feedURL) else {
            Issue.record("not followed")
            return
        }

        fixture.transport.answer(feedURL, .success(.notModified))
        #expect(await fixture.library.refresh(id) == RefreshResult(showID: id))
        #expect(fixture.transport.requests.last == .init(url: feedURL, etag: "\"v1\"", lastModified: nil))

        fixture.transport.answer(feedURL, .success(.fetched(FetchedFeed(bytes: Array("{}".utf8), finalURL: feedURL))))
        #expect(await fixture.library.refresh(id) == RefreshResult(showID: id, error: "the feed could not be read"))
        #expect(try fixture.show(id)?.refreshError == "the feed could not be read")
        #expect(try fixture.episodes(id).map(\.guid) == ["a"])
        #expect(try fixture.episodes(id).first?.inFeed == true)

        fixture.transport.answer(feedURL, .failure(FeedFetchError("the server answered 500")))
        #expect(await fixture.library.refresh(id) == RefreshResult(showID: id, error: "the server answered 500"))

        fixture.transport.answer(feedURL, .success(.notModified))
        _ = await fixture.library.refresh(id)
        #expect(try fixture.show(id)?.refreshError == nil)
    }

    @Test("a permanent redirect or itunes:new-feed-url moves the show; a temporary redirect does not")
    func moves() async throws {
        let fixture = try Fixture()
        fixture.transport.serve(feedURL, rss(items: [Item("a")]))
        guard case .followed(let id, _) = await fixture.library.follow(feedURL) else {
            Issue.record("not followed")
            return
        }
        let followedAt = TestClock.start.millisecondsSinceEpoch

        fixture.clock.advance(minutes: 1)
        let temporary = FetchedFeed(
            bytes: rss(items: [Item("a")]), finalURL: "https://cdn.example.com/today", movedPermanently: false)
        fixture.transport.answer(feedURL, .success(.fetched(temporary)))
        _ = await fixture.library.refresh(id)
        #expect(try fixture.show(id)?.feedURL == feedURL)
        #expect(try fixture.show(id)?.changedAt == followedAt)

        let permanent = FetchedFeed(
            bytes: rss(items: [Item("a")]), finalURL: "https://new.example.com/copper", movedPermanently: true)
        fixture.transport.answer(feedURL, .success(.fetched(permanent)))
        _ = await fixture.library.refresh(id)
        #expect(try fixture.show(id)?.feedURL == "https://new.example.com/copper")
        #expect(try fixture.show(id)?.changedAt == fixture.clock.now().millisecondsSinceEpoch)

        fixture.clock.advance(minutes: 1)
        fixture.transport.serve(
            "https://new.example.com/copper",
            rss(newFeedURL: "https://newer.example.com/copper", items: [Item("a")]))
        _ = await fixture.library.refresh(id)
        #expect(try fixture.show(id)?.feedURL == "https://newer.example.com/copper")
        #expect(try fixture.show(id)?.changedAt == fixture.clock.now().millisecondsSinceEpoch)
        // The id stays: it is how every device knows the show.
        #expect(try fixture.shows().map(\.showID) == [id])
    }

    @Test("refreshing all checks every show and reports what each found, in follow order")
    func refreshAll() async throws {
        let fixture = try Fixture()
        let urls = (1...6).map { "https://feeds.example.com/\($0)" }
        for (index, url) in urls.enumerated() {
            fixture.transport.serve(url, rss(title: "Show \(index)", items: [Item("a")]))
            _ = await fixture.library.follow(url)
            fixture.clock.advance(minutes: 1)
        }
        fixture.transport.serve(urls[2], rss(items: [Item("a"), Item("new", daysAgo: 0)]))
        fixture.transport.answer(urls[4], .failure(FeedFetchError("the server answered 503")))

        let results = await fixture.library.refreshAll(parallel: 3)

        #expect(results.map(\.showID) == urls.map { PodcastID.of(feedURL: $0).value })
        #expect(results[2].newGuids == ["new"])
        #expect(results[4].error == "the server answered 503")
        #expect(results.filter { $0.error == nil }.count == 5)
    }

    @Test("an OPML import follows each show once and reports the ones that failed")
    func importOPML() async throws {
        let fixture = try Fixture()
        fixture.transport.serve("https://a.example.com/1", rss(title: "One", items: [Item("a")]))
        fixture.transport.serve("https://a.example.com/2", rss(title: "Two", items: [Item("a")]))
        _ = await fixture.library.follow("https://a.example.com/2")
        let opml = """
            <?xml version="1.0"?><opml version="2.0"><head/><body>
            <outline text="Craft"><outline type="rss" text="One" xmlUrl="https://a.example.com/1"/></outline>
            <outline type="rss" text="Two" xmlUrl="https://a.example.com/2"/>
            <outline type="rss" text="Gone" xmlUrl="https://a.example.com/3"/>
            </body></opml>
            """

        let result = try await fixture.library.importOPML(Data(opml.utf8))

        #expect(result.followed == 1)
        #expect(result.alreadyFollowed == 1)
        #expect(result.failed == [.init(name: "Gone", reason: "Could not download the feed: the server answered 404")])
        #expect(try fixture.shows().count == 2)
        await #expect(throws: OPMLError.self) { try await fixture.library.importOPML(Data("<rss/>".utf8)) }
    }

    @Test("Home's window holds the last 30 days of followed shows still in their feeds, newest first")
    func recentWindow() async throws {
        let fixture = try Fixture()
        fixture.transport.serve(
            feedURL,
            rss(items: [
                Item("old", daysAgo: 31), Item("edge", daysAgo: 30), Item("new", daysAgo: 1), Item("x", daysAgo: nil),
            ]))
        guard case .followed(let id, _) = await fixture.library.follow(feedURL) else {
            Issue.record("not followed")
            return
        }
        fixture.transport.serve(feedURL, rss(items: [Item("old", daysAgo: 31), Item("edge", daysAgo: 30)]))
        fixture.clock.advance(minutes: 1)
        _ = await fixture.library.refresh(id)  // "new" and "x" drop out of the feed

        let since = Episode.recentWindowStart(now: TestClock.start)
        #expect(try fixture.read { try $0.fetch(Episode.recent(since: since)) }.map(\.guid) == ["edge"])

        fixture.transport.serve(
            feedURL, rss(items: [Item("new", daysAgo: 1), Item("x", daysAgo: nil), Item("edge", daysAgo: 30)]))
        _ = await fixture.library.refresh(id)
        // The undated episode is listed by when it was first seen (at the follow).
        #expect(try fixture.read { try $0.fetch(Episode.recent(since: since)) }.map(\.guid) == ["x", "new", "edge"])
    }

    @Test("Continue listening lists started, unfinished episodes of the library, latest touched first")
    func continueListening() async throws {
        let fixture = try Fixture()
        fixture.transport.serve(feedURL, rss(items: [Item("a"), Item("b"), Item("c"), Item("d")]))
        guard case .followed(let id, _) = await fixture.library.follow(feedURL) else {
            Issue.record("not followed")
            return
        }
        for (guid, position, played) in [("a", 60, false), ("b", 120, false), ("c", 2700, true), ("d", 0, false)] {
            fixture.clock.advance(minutes: 1)
            try await fixture.library.setProgress(
                showID: id, episodeGuid: guid, positionSec: Int64(position), durationSec: 2700, played: played)
        }
        // Progress of a show not followed here waits, unlisted.
        try await fixture.library.setProgress(
            showID: "elsewhere", episodeGuid: "z", positionSec: 5, durationSec: nil, played: false)

        let listed = try fixture.read { try $0.fetch(ListeningProgress.inProgress()) }
        #expect(listed.map(\.episodeGuid) == ["b", "a"])
    }

    @Test("every corpus feed can be followed, with one episode per item the reader kept")
    func corpusFeeds() async throws {
        let manifest =
            try JSONSerialization.jsonObject(
                with: Data(RepoRoot.bytes("fixtures/feeds/cases/manifest.json"))) as? [String: Any]
        let cases = try #require(manifest?["cases"] as? [[String: Any]])
        let fixture = try Fixture()
        var followed = 0
        for entry in cases {
            guard let name = entry["feed"] as? String, let url = entry["feedUrl"] as? String else { continue }
            let bytes = try RepoRoot.bytes("fixtures/feeds/cases/\(name)")
            guard let feed = try? FeedReader.read(bytes, feedURL: url) else { continue }  // the cases that must fail
            fixture.transport.serve(url, bytes)
            switch await fixture.library.follow(url) {
            case .followed(let id, _):
                followed += 1
                #expect(try fixture.episodes(id).count == feed.items.count, "\(name)")
            case .alreadyFollowed:
                break  // two cases may share a podcast:guid
            case .failed(let reason):
                Issue.record("\(name): \(reason)")
            }
        }
        #expect(followed >= 20)
    }

    // MARK: - A show's own settings

    @Test("a show's settings are kept within the contract's limits, and only a change is stamped")
    func showSettings() async throws {
        let fixture = try Fixture()
        fixture.transport.serve(feedURL, rss(items: [Item("a")]))
        _ = await fixture.library.follow(feedURL)
        let showID = PodcastID.of(feedURL: feedURL).value
        func show() throws -> (settings: ShowSettings, changedAt: Int64) {
            try fixture.read {
                let show = try #require(try $0.fetch(Show.withID(showID)).first)
                return (ShowSettings(show), show.changedAt)
            }
        }
        let followed = try show().changedAt

        fixture.clock.advance(minutes: 1)
        try await fixture.library.setSettings(of: showID, ShowSettings(skipIntroSec: 0, skipOutroSec: -5))
        #expect(try show().settings == ShowSettings())
        #expect(try show().changedAt == followed)  // skips of nothing are no change

        let wanted = ShowSettings(
            playbackSpeed: 1.7000000476837158, skipIntroSec: 30, skipOutroSec: 6000, autoDownload: "latest",
            notifyNewEpisodes: false)
        try await fixture.library.setSettings(of: showID, wanted)
        let kept = ShowSettings(
            playbackSpeed: 1.7, skipIntroSec: 30, skipOutroSec: 600, autoDownload: "latest", notifyNewEpisodes: false)
        #expect(try show().settings == kept)
        #expect(try show().changedAt == fixture.now)

        fixture.clock.advance(minutes: 1)
        try await fixture.library.setSettings(of: showID, wanted)
        #expect(try show().changedAt == fixture.now - 60_000)
        try await fixture.library.setSettings(of: "no such show", wanted)
    }

    @Test("the chapters a show skips are cleaned, kept beside what a newer version wrote, and can go again")
    func skipChapters() async throws {
        let fixture = try Fixture()
        fixture.transport.serve(feedURL, rss(items: [Item("a")]))
        _ = await fixture.library.follow(feedURL)
        let showID = PodcastID.of(feedURL: feedURL).value
        try fixture.write { context in
            try context.fetch(Show.withID(showID)).first?.extrasJSON = #"{"later": 1, "settings": {"later": 2}}"#
        }
        func show() throws -> Show { try fixture.read { try #require(try $0.fetch(Show.withID(showID)).first) } }

        let long = String(repeating: "a", count: 300)
        try await fixture.library.setSkipChapters(
            of: showID, [" Sponsors\n", "Sponsors", "–!", "", "A  word", long])
        #expect(try ShowSettings(show()).skipChapters == ["Sponsors", "A word", String(long.prefix(200))])
        fixture.clock.advance(minutes: 1)
        try await fixture.library.setOwnSpeed(of: showID, 1.5)
        #expect(try ShowSettings(show()).skipChapters.count == 3)
        try await fixture.library.setSkipChapters(of: showID, [])
        #expect(try ShowSettings(show()) == ShowSettings())
        #expect(try show().extrasJSON?.contains("later") == true)
        #expect(try show().changedAt == fixture.now)
    }

    @Test("a speed from the player goes to a show with its own, and to no other")
    func ownSpeed() async throws {
        let fixture = try Fixture()
        fixture.transport.serve(feedURL, rss(items: [Item("a")]))
        _ = await fixture.library.follow(feedURL)
        let showID = PodcastID.of(feedURL: feedURL).value
        func speed() throws -> Double? {
            try fixture.read { try #require(try $0.fetch(Show.withID(showID)).first).playbackSpeed }
        }
        try await fixture.library.setOwnSpeed(of: showID, 1.5)
        #expect(try speed() == nil)
        try await fixture.library.setSettings(of: showID, ShowSettings(playbackSpeed: 1.2))
        try await fixture.library.setOwnSpeed(of: showID, 1.5)
        #expect(try speed() == 1.5)
    }
}
