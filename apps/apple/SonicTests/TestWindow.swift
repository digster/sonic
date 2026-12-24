import AppKit
import Foundation
import SonicLibrary
import SonicModel
import SonicPlayback
import SwiftData
import SwiftUI
import Testing

@testable import Sonic

/// The library's window over a library in memory that follows one show, for tests of
/// what only shows once the pages are laid out in it.
@MainActor
final class TestWindow {
    let model: AppModel
    let window: NSWindow
    let showID: String

    /// Always answers with the same feed.
    private struct OneFeed: FeedTransport {
        let feed: String
        func fetch(_ url: String, etag: String?, lastModified: String?) async throws(FeedFetchError) -> FetchResult {
            .fetched(FetchedFeed(bytes: Array(feed.utf8), finalURL: url))
        }
    }

    /// The show "Copper Hour" has `episodes` episodes, "Episode 1" being the first, each with `notes`.
    init(episodes: Int = 1, notes: String = "") async throws {
        let items = (1...episodes).map {
            """
            <item><guid>\($0)</guid><title>Episode \($0)</title><description><![CDATA[\(notes)]]></description>\
            <enclosure url="https://cdn.example.com/\($0).mp3" type="audio/mpeg"/></item>
            """
        }
        let feed = "<rss version=\"2.0\"><channel><title>Copper Hour</title>\(items.joined())</channel></rss>"
        let container = try ModelContainer.library(.inMemory)
        let library = Library(container: container, transport: OneFeed(feed: feed))
        let defaults = try #require(UserDefaults(suiteName: "sonic-window-tests-\(UUID().uuidString)"))
        model = AppModel(
            container: container, library: library, refresher: Refresher(library: library, defaults: defaults),
            search: .offline(library: library.search),
            player: .forTests(library, engine: SilentEngine(), defaults: defaults),
            downloads: Downloader(
                library: library, folder: try AppModel.temporaryDownloads(),
                settings: DownloadSettings(defaults: defaults)),
            sync: .offline(library), isTestHost: true)
        _ = await model.follow("https://a.example.com/feed")
        showID = try #require(try ModelContext(container).fetch(FetchDescriptor<Show>()).first?.showID)

        window = NSWindow(
            contentViewController: NSHostingController(
                rootView: RootView().environment(model).modelContainer(container)))
        // Closing would release it once more than ARC does.
        window.isReleasedWhenClosed = false
        window.setContentSize(NSSize(width: 1100, height: 600))
        window.orderFront(nil)
    }

    func ref(_ episode: Int) -> EpisodeRef { EpisodeRef(showID: showID, guid: "\(episode)") }

    /// Waits until `condition` holds, 5 seconds at most: pages are laid out when SwiftUI gets to it.
    func until(_ condition: () -> Bool) async throws -> Bool {
        for _ in 0..<250 {
            if condition() { return true }
            try await Task.sleep(for: .milliseconds(20))
        }
        return condition()
    }

    /// Every view of a kind in the window.
    func views<T: NSView>(_ type: T.Type) -> [T] {
        func found(in view: NSView) -> [T] { (view as? T).map { [$0] } ?? view.subviews.flatMap(found) }
        return window.contentView.map(found) ?? []
    }
}
