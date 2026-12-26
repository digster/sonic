import AppKit
import Foundation
import OSLog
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

    /// A click at a place in the window, from its bottom left corner.
    func click(_ point: NSPoint) async throws {
        clicks += 1
        Probe.count += 1
        let number = Probe.count
        let left = Probe.active(Probe.seen)
        let hit = window.contentView?.superview?.hitTest(point)
        let chain = Probe.chain(hit)
        Probe.seen = Probe.seen.filter { [.began, .changed].contains($0.state) } + chain
        Probe.say("click \(number) in \(window.windowNumber) at \(point) hits \(Probe.name(hit)) left over: \(left)")
        var last = ContinuousClock.now
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let event = try #require(
                NSEvent.mouseEvent(
                    with: type, location: point, modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                    eventNumber: clicks, clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0))
            window.sendEvent(event)
            let sent = Probe.states(chain)
            // The list tells clicks from drags by gestures, which take their time.
            try await Task.sleep(for: .milliseconds(30))
            let now = ContinuousClock.now
            Probe.say("click \(number) \(type == .leftMouseDown ? "down" : "up") \(sent), after \(now - last) \(Probe.states(chain)) path \(model.path.count)")
            last = now
        }
    }
    private var clicks = 0

    /// Every view of a kind in the window.
    func views<T: NSView>(_ type: T.Type) -> [T] {
        func found(in view: NSView) -> [T] { (view as? T).map { [$0] } ?? view.subviews.flatMap(found) }
        return window.contentView.map(found) ?? []
    }
}

/// Throwaway: what the probe of clicks writes to the system's log.
@MainActor
enum Probe {
    static var count = 0
    static var seen = [NSGestureRecognizer]()
    private static let log = Logger(subsystem: "io.github.digster.sonic", category: "probe")

    static func say(_ line: String) { log.notice("\(line, privacy: .public)") }
    static func name(_ thing: Any?) -> String { thing.map { String(String(describing: type(of: $0)).prefix(28)) } ?? "nothing" }

    static func chain(_ view: NSView?) -> [NSGestureRecognizer] {
        var (found, next) = ([NSGestureRecognizer](), view)
        while let here = next {
            found += here.gestureRecognizers
            next = here.superview
        }
        return found
    }
    static func states(_ recognizers: [NSGestureRecognizer]) -> String {
        recognizers.map { "\(name($0).prefix(12)).\($0.state.rawValue)" }.joined(separator: " ")
    }
    static func active(_ recognizers: [NSGestureRecognizer]) -> String {
        states(recognizers.filter { [.began, .changed].contains($0.state) })
    }
}
