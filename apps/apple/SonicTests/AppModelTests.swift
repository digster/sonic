import Foundation
import SonicLibrary
import SonicModel
import SonicPlayback
import SwiftData
import Synchronization
import Testing

@testable import Sonic

/// Serves fixed feed bytes by address; anything else is a 404.
private final class StaticTransport: FeedTransport {
    private let feeds: Mutex<[String: [UInt8]]>

    init(_ feeds: [String: String]) {
        self.feeds = Mutex(feeds.mapValues { Array($0.utf8) })
    }

    func fetch(_ url: String, etag: String?, lastModified: String?) async throws(FeedFetchError) -> FetchResult {
        guard let bytes = feeds.withLock({ $0[url] }) else { throw FeedFetchError("the server answered 404") }
        return .fetched(FetchedFeed(bytes: bytes, finalURL: url))
    }
}

private func feed(_ title: String) -> String {
    """
    <rss version="2.0"><channel><title>\(title)</title>\
    <item><guid>1</guid><title>One</title><enclosure url="https://cdn.example.com/1.mp3" type="audio/mpeg"/></item>\
    </channel></rss>
    """
}

@MainActor
@Suite("App model")
struct AppModelTests {
    let model: AppModel

    init() throws {
        let container = try ModelContainer.library(.inMemory)
        let library = Library(
            container: container,
            transport: StaticTransport([
                "https://a.example.com/feed": feed("Copper Hour"), "https://b.example.com/feed": feed("Paper Rockets"),
            ]))
        let defaults = try #require(UserDefaults(suiteName: "sonic-app-tests-\(UUID().uuidString)"))
        model = AppModel(
            container: container, library: library, refresher: Refresher(library: library, defaults: defaults),
            search: .offline(), player: .forTests(library, defaults: defaults),
            downloads: Downloader(
                library: library, folder: try AppModel.temporaryDownloads(),
                settings: DownloadSettings(defaults: defaults)),
            sync: .offline(library), isTestHost: true)
    }

    @Test("following a show opens its page; a failure says why and stays put")
    func follow() async throws {
        model.open(.episode(showID: "x", guid: "y"))
        #expect(await model.follow("a.example.com/feed") == nil)
        let id = try #require(try ModelContext(model.container).fetch(FetchDescriptor<Show>()).first?.showID)
        #expect(model.selection == .show(id))
        #expect(model.path.isEmpty)

        #expect(
            await model.follow("https://missing.example.com/feed")
                == "Could not download the feed: the server answered 404")
        #expect(model.selection == .show(id))
    }

    @Test("unfollowing the open show goes Home; unfollowing another closes its pages")
    func unfollow() async throws {
        _ = await model.follow("https://a.example.com/feed")
        _ = await model.follow("https://b.example.com/feed")
        let shows = try ModelContext(model.container).fetch(FetchDescriptor<Show>(sortBy: [SortDescriptor(\.title)]))
        let (a, b) = (shows[0], shows[1])
        #expect(a.title == "Copper Hour")

        model.selection = .show(a.showID)
        model.open(.episode(showID: b.showID, guid: "1"))
        model.openGroups = [a.showID, b.showID]
        model.askToUnfollow(b)
        #expect(model.isUnfollowConfirmationShown)
        #expect(model.pendingUnfollow == PendingUnfollow(showID: b.showID, title: "Paper Rockets"))

        await model.unfollow(b.showID)
        #expect(!model.isUnfollowConfirmationShown)
        #expect(model.selection == .show(a.showID))
        #expect(model.path.isEmpty)
        #expect(model.openGroups == [a.showID])

        await model.unfollow(a.showID)
        #expect(model.selection == .place(.home))
        #expect(try ModelContext(model.container).fetch(FetchDescriptor<Show>()).isEmpty)
    }

    @Test("changing the sidebar selection clears the pages pushed on the old one")
    func selectionClearsPath() {
        model.open(.show("a"))
        model.selection = .place(.saved)
        #expect(model.path.isEmpty)
    }

    @Test("a page that is in front is not opened again")
    func openTwice() {
        model.open(.show("a"))
        model.open(.show("a"))
        #expect(model.path == [.show("a")])
        model.open(.episode(showID: "a", guid: "1"))
        model.open(.show("a"))
        #expect(model.path == [.show("a"), .episode(showID: "a", guid: "1"), .show("a")])

        // The sidebar shows it already.
        model.selection = .show("b")
        model.open(.show("b"))
        #expect(model.path.isEmpty)
        // But not while a search has its place: from the results it opens, from the player they go.
        model.search.text = "bread"
        model.open(.show("b"))
        #expect(model.path == [.show("b")])
        model.path = []
        model.open(.show("b"), leavingSearch: true)
        #expect(model.path.isEmpty && !model.search.isActive)
    }

    @Test("a search that begins or ends closes the pages, but not the one it ends for")
    func searchAndPages() {
        model.open(.show("a"))
        model.search.text = "bread"
        #expect(model.path.isEmpty)
        // More words are the same search.
        model.open(.show("a"))
        model.search.text = "bread and butter"
        #expect(model.path == [.show("a")])
        model.search.clear()
        #expect(model.path.isEmpty)

        model.search.text = "bread"
        model.openEpisodePage(EpisodeRef(showID: "a", guid: "1"))
        #expect(model.path == [.episode(showID: "a", guid: "1")])
        #expect(!model.search.isActive)
    }

    @Test("an import's alert says what was followed, what was there already and what failed")
    func importNotice() {
        let all = Notice.imported(ImportResult(followed: 3, alreadyFollowed: 0, failed: []))
        #expect(all.title == "Followed 3 shows")
        #expect(all.message.isEmpty)

        let mixed = Notice.imported(
            ImportResult(
                followed: 1, alreadyFollowed: 2,
                failed: [.init(name: "Gone", reason: "Could not download the feed: the server answered 404")]))
        #expect(mixed.title == "Followed 1 of 2 shows")
        #expect(
            mixed.message
                == "2 shows were already followed.\nThese could not be followed:\n• Gone: Could not download the feed: the server answered 404"
        )

        #expect(
            Notice.imported(ImportResult(followed: 0, alreadyFollowed: 4, failed: [])).title == "No new shows to follow"
        )
    }

    @Test("importing a file that is not OPML shows why")
    func importBadFile() async throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "not-opml-\(UUID().uuidString).xml")
        try Data("<rss/>".utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        await model.importOPML(from: file)
        #expect(
            model.notice == Notice(title: "The file could not be imported", message: "The file is not an OPML list."))
        #expect(!model.isImporting)
        model.isNoticeShown = false
        #expect(model.notice == nil)
    }

    @Test("exporting opens the save panel with the shows, or says there are none")
    func exportSubscriptions() async throws {
        await model.exportSubscriptions()
        #expect(model.notice?.title == "No shows to export")
        #expect(model.subscriptionExport == nil)

        _ = await model.follow("https://a.example.com/feed")
        await model.exportSubscriptions()
        let opml = try #require(model.subscriptionExport?.text)
        #expect(try OPML.read(Data(opml.utf8)).map(\.title) == ["Copper Hour"])
        #expect(TextFile.writableContentTypes.contains(TextFile.opml))
        #expect(TextFile.opml.preferredFilenameExtension == "opml")
    }

    @Test("initials stand in for missing artwork")
    func initials() {
        #expect(Artwork.initials(of: "Copper Hour") == "CH")
        #expect(Artwork.initials(of: "the slow lathe") == "TS")
        #expect(Artwork.initials(of: "99% Invisible") == "9I")
        #expect(Artwork.initials(of: nil) == "")
    }

    @Test("Home's window starts on the hour, 30 days back")
    func windowStart() {
        let start = HomeView.windowStart(now: .init(millisecondsSinceEpoch: 1_797_710_123_456))
        #expect(start % 3_600_000 == 0)
        #expect(1_797_710_123_456 - start >= 30 * 86_400_000)
        #expect(1_797_710_123_456 - start < 30 * 86_400_000 + 3_600_000)
    }

    @Test("the player's episode page opens once, leaving search")
    func openEpisodePage() {
        let ref = EpisodeRef(showID: "show", guid: "1")
        model.search.text = "copper"
        model.openEpisodePage(ref)
        model.openEpisodePage(ref)
        #expect(model.path == [.episode(showID: "show", guid: "1")])
        #expect(model.search.text.isEmpty)
    }

    @Test("Play Next and Play Last line episodes up; marking played writes progress")
    func queueAndMark() async throws {
        _ = await model.follow("https://a.example.com/feed")
        _ = await model.follow("https://b.example.com/feed")
        let shows = try ModelContext(model.container).fetch(FetchDescriptor<Show>(sortBy: [SortDescriptor(\.title)]))
        let a = EpisodeRef(showID: shows[0].showID, guid: "1")
        let b = EpisodeRef(showID: shows[1].showID, guid: "1")

        model.playLast(a)
        try await until { await model.library.upNext() == [a] }
        model.playNext(b)
        try await until { await model.library.upNext() == [b, a] }
        model.removeFromUpNext(b)
        try await until { await model.library.upNext() == [a] }

        model.setPlayed(a, true)
        try await until {
            (try? ModelContext(model.container).fetch(FetchDescriptor<ListeningProgress>()).first?.played) == true
        }
        #expect(model.notice == nil)
    }

    @Test("saving an episode keeps it, even after its show is unfollowed")
    func saved() async throws {
        _ = await model.follow("https://a.example.com/feed")
        let show = try #require(try ModelContext(model.container).fetch(FetchDescriptor<Show>()).first)
        let ref = EpisodeRef(showID: show.showID, guid: "1")
        func savedTitles() -> [String?] {
            ((try? ModelContext(model.container).fetch(SavedEpisode.all())) ?? []).map(\.title)
        }

        model.setSaved(ref, true)
        try await until { savedTitles() == ["One"] }
        await model.unfollow(show.showID)
        #expect(savedTitles() == ["One"])
        #expect(await model.library.playable(ref)?.title == "One")

        model.setSaved(ref, false)
        try await until { savedTitles().isEmpty }
        #expect(model.notice == nil)
    }

    /// Waits up to two seconds for `condition`: the model's actions run in tasks of their own.
    private func until(_ condition: () async -> Bool) async throws {
        for _ in 0..<100 {
            if await condition() { return }
            try await Task.sleep(for: .milliseconds(20))
        }
        Issue.record("the condition never held")
    }

    @Test("words the library has no use for go to the search for new shows, and leave the sidebar")
    func findNewShows() async throws {
        model.librarySearch = "copper hour"
        #expect(!model.search.isActive)  // narrowing the sidebar searches nothing else
        model.findNewShows()
        #expect(model.librarySearch.isEmpty)
        #expect(model.search.text == "copper hour")
        #expect(model.search.isActive)
    }

    @Test("a search of the sidebar leaves the page where it is")
    func librarySearchKeepsPlace() async throws {
        model.selection = .show("a-show")
        model.open(.episode(showID: "a-show", guid: "a"))
        model.librarySearch = "something else"
        #expect(model.selection == .show("a-show"))
        #expect(model.path == [.episode(showID: "a-show", guid: "a")])
    }

    @Test("seconds are read as they are typed")
    func typedSeconds() {
        #expect(SecondsField.seconds(typed: "45") == 45)
        #expect(SecondsField.seconds(typed: "4 5s") == 45)
        #expect(SecondsField.seconds(typed: "") == nil)
        #expect(SecondsField.seconds(typed: "0") == nil)
        #expect(SecondsField.seconds(typed: "601") == 600)
        #expect(SecondsField.seconds(typed: "99999999999999999999") == 600)
    }
}

/// The speakers in the app; what they do is SonicKit's (`SoundOutputsTests`).
@MainActor
@Suite("Speakers in the app")
struct SpeakersModelTests {
    @Test("the test host has none, and macOS is told what Sonic looks for and why")
    func permission() throws {
        let model = AppModel.preview()
        model.outputs.startLooking()
        #expect(model.outputs.search == .off && model.outputs.found.isEmpty)
        let info = Bundle.main
        #expect(info.object(forInfoDictionaryKey: "NSBonjourServices") as? [String] == ["_googlecast._tcp"])
        #expect((info.object(forInfoDictionaryKey: "NSLocalNetworkUsageDescription") as? String)?.isEmpty == false)
    }
}
