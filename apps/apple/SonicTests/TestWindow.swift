import AppKit
import Foundation
import SonicLibrary
import SonicModel
import SonicPlayback
import SwiftData
import SwiftUI
import Testing

@testable import Sonic

/// The tests that look at a window and click in it, one after another: side by side they keep
/// each other from drawing, and a click that takes too long is none.
@Suite("In the window", .serialized)
enum WindowTests {}

/// The library's window over a library in memory that follows one show, for tests of
/// what only shows once the pages are laid out in it.
@MainActor
final class TestWindow {
    let model: AppModel
    let window: NSWindow
    let showID: String

    /// Takes clicks as the window in front does, whatever else is on the screen.
    private final class FrontWindow: NSWindow {
        override var isKeyWindow: Bool { true }
    }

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
            sync: .offline(library), sidebarOrder: SidebarOrder(library: library, defaults: defaults),
            isTestHost: true)
        _ = await model.follow("https://a.example.com/feed")
        showID = try #require(try ModelContext(container).fetch(FetchDescriptor<Show>()).first?.showID)

        window = FrontWindow(
            contentViewController: NSHostingController(
                rootView: RootView().environment(model).modelContainer(container)))
        // Closing would release it once more than ARC does.
        window.isReleasedWhenClosed = false
        window.setContentSize(NSSize(width: 1100, height: 600))
        window.orderFront(nil)
    }

    func ref(_ episode: Int) -> EpisodeRef { EpisodeRef(showID: showID, guid: "\(episode)") }

    /// Waits until `condition` holds, 3 seconds at most: pages are laid out when SwiftUI gets to it.
    func until(_ condition: () -> Bool) async throws -> Bool {
        for _ in 0..<150 {
            if condition() { return true }
            try await Task.sleep(for: .milliseconds(20))
        }
        return condition()
    }

    /// Waits until the window has come to rest, 5 seconds at most. A page comes in over several
    /// frames, which take as long as the machine is busy, and a click on what still moves is lost.
    func settle() async throws {
        var (quiet, last) = (0, [NSRect]())
        for _ in 0..<250 where quiet < 12 {
            let start = ContinuousClock.now
            try await Task.sleep(for: .milliseconds(20))
            let places = views(NSTableView.self).flatMap { list in
                (0..<min(list.numberOfRows, 4)).map { list.convert(list.rect(ofRow: $0), to: nil) }
            }
            // A sleep that takes much longer than asked: the main thread had something to do.
            quiet = ContinuousClock.now - start < .milliseconds(45) && places == last ? quiet + 1 : 0
            last = places
        }
    }

    /// The list in the detail pane.
    var list: NSTableView? { views(NSTableView.self).max { $0.frame.width < $1.frame.width } }

    /// A click at a place in the window, from its bottom left corner. It goes through the app's queue,
    /// as a real one does. Given straight to the window, one is lost now and then: two seconds after a
    /// click that was a tap, AppKit looks for gestures that got stuck, and takes a button that is held
    /// down just then for one.
    func click(_ point: NSPoint) async throws {
        clicks += 1
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let event = try #require(
                NSEvent.mouseEvent(
                    with: type, location: point, modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                    eventNumber: clicks, clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0))
            NSApp.postEvent(event, atStart: false)
            // The list tells clicks from drags by gestures, which take their time.
            try await Task.sleep(for: .milliseconds(30))
        }
    }
    private var clicks = 0

    /// Every view of a kind in the window.
    func views<T: NSView>(_ type: T.Type) -> [T] {
        func found(in view: NSView) -> [T] { (view as? T).map { [$0] } ?? view.subviews.flatMap(found) }
        return window.contentView.map(found) ?? []
    }
}
