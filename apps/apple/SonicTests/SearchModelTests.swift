import Foundation
import SonicDirectory
import SonicLibrary
import SonicModel
import SonicPlayback
import SwiftData
import Synchronization
import Testing

@testable import Sonic

/// Waits (up to two seconds) until `condition` holds, checking every few milliseconds.
@MainActor
private func until(_ condition: () -> Bool) async -> Bool {
    for _ in 0..<400 {
        if condition() { return true }
        try? await Task.sleep(for: .milliseconds(5))
    }
    return condition()
}

nonisolated private func show(_ id: Int64, _ title: String) -> DirectoryShow {
    DirectoryShow(id: id, feedURL: "https://feeds.example.com/\(id).xml", title: title)
}

@MainActor
@Suite("Search")
struct SearchModelTests {
    @Test("typing searches once, for the text it settles on")
    func debounce() async {
        let asked = Mutex<[SearchInput]>([])
        let search = SearchModel(debounce: .milliseconds(40)) { input in
            asked.withLock { $0.append(input) }
            return .shows([show(1, "Copper Hour")], .search("cop"))
        }
        search.text = "c"
        search.text = "co"
        search.text = "cop"
        #expect(search.isActive)
        #expect(search.phase == .searching)
        #expect(await until { if case .found = search.phase { true } else { false } })
        try? await Task.sleep(for: .milliseconds(80))
        #expect(asked.withLock { $0 } == [.terms("cop")])
    }

    @Test("the library is looked through as words are typed, and not for a pasted link")
    func library() async {
        let search = SearchModel(debounce: .seconds(60), library: { LibraryFound(query: $0) }) { _ in .nothing }
        search.text = "cop"
        #expect(await until { search.library?.query == LibraryQuery(text: "cop") })
        search.scope = .episodes
        search.filter.saved = true
        #expect(await until { search.library?.query.filter == EpisodeFilter(saved: true) })
        search.text = "https://open.spotify.com/show/4rOoJ6Egrf8K2IrywzwOMk"
        #expect(search.library == nil)
        search.text = ""
        #expect(search.scope == .all && search.filter.isEmpty)
    }

    @Test("a library's answer that a newer one overtook is dropped")
    func staleLibraryAnswer() async {
        let search = SearchModel(
            debounce: .seconds(60),
            library: { query in
                if query.text == "slow" { try? await Task.sleep(for: .milliseconds(100)) }
                return LibraryFound(query: query)
            }
        ) { _ in .nothing }
        search.text = "slow"
        search.text = "fast"
        #expect(await until { search.library?.query.text == "fast" })
        try? await Task.sleep(for: .milliseconds(200))
        #expect(search.library?.query.text == "fast")
    }

    @Test("a search made is kept across launches, one only typed or a link is not")
    func recent() throws {
        let name = "search-tests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let search = SearchModel(debounce: .seconds(60), defaults: defaults) { _ in .nothing }
        search.text = "brea"
        search.text = "bread"
        #expect(search.recent.isEmpty)
        search.submit()
        search.text = "https://feeds.example.com/a.xml"
        search.submit()
        search.text = "chips"
        search.remember()
        #expect(search.recent == ["chips", "bread"])
        #expect(SearchModel(defaults: defaults) { _ in .nothing }.recent == ["chips", "bread"])
        search.forgetRecent()
        #expect(SearchModel(defaults: defaults) { _ in .nothing }.recent.isEmpty)
    }

    @Test("an answer that arrives after a newer search started is dropped")
    func staleAnswer() async {
        let search = SearchModel(debounce: .zero) { input in
            if input == .terms("slow") {
                try? await Task.sleep(for: .milliseconds(150))
                return .shows([show(1, "Slow")], .search("slow"))
            }
            return .shows([show(2, "Fast")], .search("fast"))
        }
        search.text = "slow"
        search.text = "fast"
        let fast = SearchModel.Phase.found(.shows([show(2, "Fast")], .search("fast")))
        #expect(await until { search.phase == fast })
        try? await Task.sleep(for: .milliseconds(250))
        #expect(search.phase == fast)
    }

    @Test("a newer search keeps the last answer on screen until it arrives")
    func refreshing() async {
        let release = Mutex(false)
        let search = SearchModel(debounce: .zero) { input in
            if input == .terms("second") {
                while !release.withLock({ $0 }) { try? await Task.sleep(for: .milliseconds(5)) }
            }
            return .nothing
        }
        search.text = "first"
        #expect(await until { search.phase == .found(.nothing) })
        search.text = "second"
        #expect(search.isRefreshing)
        #expect(search.phase == .found(.nothing))
        release.withLock { $0 = true }
        #expect(await until { !search.isRefreshing })
    }

    @Test("a failure says why; Try Again searches again; clearing closes the page")
    func failureAndClear() async {
        let attempts = Mutex(0)
        let search = SearchModel(debounce: .zero) { _ throws(DirectoryError) in
            if attempts.withLock({
                $0 += 1; return $0
            }) == 1 {
                throw DirectoryError(.offline, "You’re offline.")
            }
            return .nothing
        }
        search.text = "copper"
        #expect(await until { search.phase == .failed("You’re offline.") })
        search.retry()
        #expect(await until { search.phase == .found(.nothing) })
        search.clear()
        #expect(search.phase == .idle)
        #expect(!search.isActive)
        search.text = "   "
        #expect(!search.isActive)
    }

    @Test("followed results: by the library's address, or by search's record while the show is followed")
    func followedShows() {
        let followed = FollowedShows(
            library: [("https://a.example.com/feed", "A"), ("https://moved.example.com/feed", "B")],
            followedFromSearch: ["https://old.example.com/feed": "B", "https://gone.example.com/feed": "C"])
        #expect(followed.showID(forFeed: "https://a.example.com/feed") == "A")
        #expect(followed.showID(forFeed: "https://old.example.com/feed") == "B")  // moved since
        #expect(followed.showID(forFeed: "https://gone.example.com/feed") == nil)  // unfollowed since
        #expect(followed.showID(forFeed: "https://other.example.com/feed") == nil)
    }
}

/// Serves one feed; anything else is a 404.
private final class OneFeed: FeedTransport {
    func fetch(_ url: String, etag: String?, lastModified: String?) async throws(FeedFetchError) -> FetchResult {
        guard url == "https://feeds.example.com/1.xml" else { throw FeedFetchError("the server answered 404") }
        let feed = """
            <rss version="2.0"><channel><title>Copper Hour</title>\
            <item><guid>1</guid><title>One</title><enclosure url="https://cdn.example.com/1.mp3"/></item>\
            </channel></rss>
            """
        return .fetched(FetchedFeed(bytes: Array(feed.utf8), finalURL: url))
    }
}

@MainActor
@Suite("Following from search")
struct FollowFoundTests {
    let model: AppModel

    init() throws {
        let container = try ModelContainer.library(.inMemory)
        let library = Library(container: container, transport: OneFeed())
        let defaults = try #require(UserDefaults(suiteName: "sonic-search-tests-\(UUID().uuidString)"))
        model = AppModel(
            container: container, library: library, refresher: Refresher(library: library, defaults: defaults),
            search: .offline(), player: .forTests(library, defaults: defaults),
            downloads: Downloader(
                library: library, folder: try AppModel.temporaryDownloads(),
                settings: DownloadSettings(defaults: defaults)),
            sync: .offline(library), isTestHost: true)
    }

    @Test("following a result stays on the results and records the show")
    func follow() async throws {
        model.search.text = "copper"
        model.open(.preview(ShowPreviewRequest(feedURL: "https://feeds.example.com/1.xml", listing: nil)))
        await model.followFound("https://feeds.example.com/1.xml")
        let id = try #require(try ModelContext(model.container).fetch(FetchDescriptor<Show>()).first?.showID)
        #expect(model.search.followedFeeds == ["https://feeds.example.com/1.xml": id])
        #expect(model.search.following.isEmpty)
        #expect(model.selection == .place(.home))
        #expect(model.path.count == 1)
        #expect(model.notice == nil)
    }

    @Test("a result that cannot be followed says why")
    func failure() async {
        await model.followFound("https://feeds.example.com/missing.xml")
        #expect(model.notice?.title == "The show could not be followed")
        #expect(model.search.followedFeeds.isEmpty)
        #expect(model.search.following.isEmpty)
    }

    @Test("unfollowing a show leaves a preview open; ⌘F asks for the field")
    func unfollowKeepsPreviews() async {
        model.open(.preview(ShowPreviewRequest(feedURL: "https://feeds.example.com/1.xml", listing: nil)))
        await model.unfollow("some-show")
        #expect(model.path.count == 1)
        let before = model.searchFocusRequests
        model.focusSearch()
        #expect(model.searchFocusRequests == before + 1)
    }
}
