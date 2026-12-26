import AppKit
import SonicLibrary
import SonicModel
import SwiftData
import SwiftUI
import Testing

@testable import Sonic

@MainActor
@Suite("The sidebar's order")
struct SidebarOrderTests {
    private let library: Library
    private let defaults: UserDefaults
    private let a = EpisodeRef(showID: "a", guid: "1")
    private let b = EpisodeRef(showID: "b", guid: "1")

    init() throws {
        library = Library(container: try ModelContainer.library(.inMemory))
        defaults = try #require(UserDefaults(suiteName: "sonic-sidebar-order-\(UUID().uuidString)"))
    }

    private func hear(_ ref: EpisodeRef, at time: Int64) async throws {
        try await library.recordListening(
            ref, startedAt: Instant(millisecondsSinceEpoch: time), listenedSec: 60, completed: false)
    }

    /// Waits until `condition` holds, 3 seconds at most.
    private func until(_ condition: () -> Bool) async throws -> Bool {
        for _ in 0..<150 where !condition() { try await Task.sleep(for: .milliseconds(20)) }
        return condition()
    }

    @Test("it is Recents until another is chosen, which is kept")
    func kept() {
        let order = SidebarOrder(library: library, defaults: defaults)
        #expect(order.sort == LibrarySort(.recents))
        order.sort = LibrarySort(.added, reversed: true)
        #expect(SidebarOrder(library: library, defaults: defaults).sort == LibrarySort(.added, reversed: true))
        defaults.set("by colour", forKey: "library.sort")
        #expect(SidebarOrder(library: library, defaults: defaults).sort == LibrarySort(.recents))
    }

    @Test("it follows what is heard, however much comes at once")
    func follows() async throws {
        try await hear(a, at: 100)
        let order = SidebarOrder(library: library, defaults: defaults)
        #expect(order.lastHeard == nil)
        #expect(try await until { order.lastHeard?.shows == ["a": 100] })
        for time in 200..<220 { try await hear(b, at: Int64(time)) }
        #expect(try await until { order.lastHeard?.shows == ["a": 100, "b": 219] })
    }

    @Test("it follows the episodes that come in, and is not known before they have been read")
    func updates() async throws {
        let feed = """
            <rss version="2.0"><channel><title>Copper Hour</title><item><guid>1</guid><title>One</title>\
            <pubDate>Thu, 01 Jan 1970 00:00:07 GMT</pubDate>\
            <enclosure url="https://cdn.example.com/1.mp3" type="audio/mpeg"/></item></channel></rss>
            """
        let library = Library(
            container: try ModelContainer.library(.inMemory), transport: TestWindow.OneFeed(feed: feed))
        let order = SidebarOrder(library: library, defaults: defaults)
        order.sort = LibrarySort(.updated)
        #expect(!order.isKnown)
        #expect(try await until { order.isKnown })
        #expect(order.lastUpdated == [:])
        _ = await library.follow("https://a.example.com/feed")
        #expect(try await until { order.lastUpdated?.values.map(\.self) == [7000] })
    }

    @Test("an episode counts from when it begins to play, and still does once it is paused")
    func playing() async throws {
        try await hear(b, at: 100)
        let order = SidebarOrder(library: library, defaults: defaults)
        let before = Instant.now().millisecondsSinceEpoch
        order.playing(a)
        #expect(try await until { (order.lastHeard?.shows["a"] ?? 0) >= before })
        order.playing(nil)
        // Something else is heard, on the phone: what was read before is read again.
        try await hear(b, at: 200)
        #expect(try await until { order.lastHeard?.shows["b"] == 200 })
        #expect((order.lastHeard?.shows["a"] ?? 0) >= before)
    }

    @Test("the menu ticks what is chosen, and choosing it again turns it round")
    func menu() throws {
        let order = SidebarOrder(library: library, defaults: defaults)
        /// The menu as it would open now.
        func opened() -> NSMenu {
            let menu = NSHostingMenu(
                rootView: LibrarySortChoices(sort: Binding(get: { order.sort }, set: { order.sort = $0 })))
            menu.update()
            return menu
        }
        func choose(_ title: String) throws {
            // The items do not keep their menu.
            let menu = opened()
            let index = menu.indexOfItem(withTitle: title)
            try #require(index >= 0)
            menu.performActionForItem(at: index)
        }
        func ticked() -> [String] { opened().items.filter { $0.state == .on }.map(\.title) }

        #expect(
            opened().items.filter { !$0.isSeparatorItem }.map(\.title) == [
                "Sort By", "Recents", "Recently Added", "Recently Updated", "Alphabetical", "Latest First",
                "Oldest First",
            ])
        #expect(ticked() == ["Recents", "Latest First"])
        try choose("Recents")
        #expect(ticked() == ["Recents", "Oldest First"])
        try choose("Recently Updated")
        #expect(ticked() == ["Recently Updated", "Latest First"])
        try choose("Alphabetical")
        #expect(ticked() == ["Alphabetical", "A to Z"])
        try choose("Z to A")
        #expect(order.sort == LibrarySort(.alphabetical, reversed: true))
        // The way round it already is stays as it is.
        try choose("Z to A")
        #expect(order.sort == LibrarySort(.alphabetical, reversed: true))
    }
}

extension WindowTests {
    @MainActor
    @Suite("The sidebar's order on screen")
    struct SortedSidebarTests {
        @Test("the shows are listed as chosen, and what is heard moves up")
        func sorted() async throws {
            let test = try await TestWindow()
            defer { test.window.close() }
            let context = ModelContext(test.model.container)
            // The one followed first had an episode last.
            for (index, name) in ["Night Owls", "Morning Brief"].enumerated() {
                let show = Show(
                    showID: name, feedURL: "https://e.com/\(index)", subscribedAt: Int64(index + 1), changedAt: 1)
                show.title = name
                context.insert(show)
                context.insert(Episode(showID: name, guid: "1", firstSeenAt: 1, publishedAt: Int64(100 - index)))
            }
            try context.save()
            try await test.settle()

            /// The shows as the sidebar has them, by selecting each: they are its last rows.
            func listed() async throws -> [String] {
                let list = try #require(test.views(NSTableView.self).min { $0.frame.width < $1.frame.width })
                var found: [String] = []
                for row in list.numberOfRows - 3..<list.numberOfRows {
                    let before = test.model.selection
                    list.selectRowIndexes([row], byExtendingSelection: false)
                    _ = try await test.until { test.model.selection != before }
                    guard case .show(let id) = test.model.selection else { continue }
                    found.append(id == test.showID ? "Copper Hour" : id)
                }
                return found
            }

            // Copper Hour has just been followed, the others were long ago.
            #expect(try await listed() == ["Copper Hour", "Morning Brief", "Night Owls"])
            test.model.sidebarOrder.sort = LibrarySort(.alphabetical, reversed: true)
            try await test.settle()
            #expect(try await listed() == ["Night Owls", "Morning Brief", "Copper Hour"])
            // The library announces its own saves, not those of this test's context: follow the show anew.
            await test.model.unfollow(test.showID)
            _ = await test.model.follow("https://a.example.com/feed")
            #expect(try await test.until { test.model.sidebarOrder.lastUpdated?.count == 3 })
            test.model.sidebarOrder.sort = LibrarySort(.updated)
            try await test.settle()
            #expect(try await listed() == ["Copper Hour", "Night Owls", "Morning Brief"])
            test.model.sidebarOrder.sort = LibrarySort()
            try await test.model.library.recordListening(
                EpisodeRef(showID: "Night Owls", guid: "1"), startedAt: .now(), listenedSec: 60, completed: false)
            #expect(try await test.until { test.model.sidebarOrder.lastHeard?.shows["Night Owls"] != nil })
            try await test.settle()
            #expect(try await listed() == ["Night Owls", "Copper Hour", "Morning Brief"])
        }
    }
}
