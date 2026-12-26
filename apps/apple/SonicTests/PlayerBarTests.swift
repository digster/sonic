import AppKit
import SwiftData
import SwiftUI
import Testing

@testable import Sonic

extension WindowTests {
    /// The player bar and the pages under it.
    @MainActor
    @Suite("The player bar in the window")
    struct PlayerBarTests {
        /// The scroll views of the sidebar and of the page, once both are there.
        private func scrollers(_ test: TestWindow) -> (sidebar: NSScrollView, page: NSScrollView)? {
            let tall = test.views(NSScrollView.self).filter { $0.frame.height > 200 }
                .sorted { $0.frame.width < $1.frame.width }
            guard tall.count >= 2, let sidebar = tall.first, let page = tall.last else { return nil }
            return (sidebar, page)
        }

        /// How far above the window's bottom edge a scroll view ends.
        private func edge(_ view: NSScrollView) -> CGFloat { view.convert(view.bounds, to: nil).minY }
        /// The same for where its last line comes to rest: what it keeps clear counts too.
        private func floor(_ view: NSScrollView) -> CGFloat { edge(view) + view.contentInsets.bottom }

        @Test("a page goes on under the bar, and scrolls until its last line is above it", arguments: [true, false])
        func room(onEpisodePage: Bool) async throws {
            let notes = (1...80).map { "<p>Line \($0)</p>" }.joined()
            let test = try await TestWindow(episodes: 40, notes: notes)
            defer { test.window.close() }
            // An episode's page is a `ScrollView`, and a show's a `List`.
            if onEpisodePage { test.model.openEpisodePage(test.ref(1)) }
            #expect(try await test.until { scrollers(test) != nil })
            #expect(floor(try #require(scrollers(test)).page) < 1, "with nothing in the player, pages reach the edge")

            await test.model.player.play(test.ref(2))
            #expect(try await test.until { scrollers(test).map { floor($0.page) > 60 } ?? false })
            let (sidebar, page) = try #require(scrollers(test))
            #expect(edge(page) < 1)
            // The bar is over the page alone.
            #expect(floor(sidebar) < 1)
        }

        /// A place in the bar, right of the picture. The title is over the show's name.
        private func inBar(_ test: TestWindow, title: Bool) throws -> NSPoint {
            let sidebar = try #require(scrollers(test)).sidebar
            return NSPoint(x: sidebar.convert(sidebar.bounds, to: nil).maxX + 110, y: title ? 55 : 40)
        }

        @Test("it stays where it is over a page that opens on top of the others")
        func pushed() async throws {
            let test = try await TestWindow(episodes: 3)
            defer { test.window.close() }
            await test.model.player.play(test.ref(2))
            test.model.openEpisodePage(test.ref(1))
            try await test.settle()
            // The next page covers whatever belongs to the stack of pages, so a click tells.
            try await test.click(try inBar(test, title: true))
            #expect(
                try await test.until { test.model.path.last == .episode(showID: test.showID, guid: "2") },
                "\(test.model.path)")
        }

        /// How far the last menu in the bar is from the window's right edge; nil without a bar.
        private func gap(_ test: TestWindow) -> CGFloat? {
            let menus = test.views(NSPopUpButton.self).map { $0.convert($0.bounds, to: nil) }
            return menus.filter { $0.maxY < 90 }.map(\.maxX).max().map { test.window.frame.width - $0 }
        }

        @Test("resizing the window moves the bar along, and draws neither the sidebar nor the page anew")
        func resized() async throws {
            let test = try await TestWindow(episodes: 40)
            defer { test.window.close() }
            await test.model.player.play(test.ref(2))
            for place in [SidebarSelection.place(.home), .show(test.showID)] {
                test.model.selection = place
                #expect(try await test.until { gap(test) != nil })
                try await test.settle()
                let before = try #require(gap(test))
                BodyRuns.reset()
                for step in 1...20 {
                    test.window.setContentSize(NSSize(width: 1100 + 10 * step, height: 600 + step))
                    test.window.layoutIfNeeded()
                    try await Task.sleep(for: .milliseconds(10))
                }
                #expect(try await test.until { gap(test).map { abs($0 - before) < 1 } ?? false })
                #expect(BodyRuns.counts.isEmpty, "\(place): \(BodyRuns.counts)")
                test.window.setContentSize(NSSize(width: 1100, height: 600))
            }
        }

        @Test("it fits the narrowest page, in two rows, and has one where there is room")
        func rows() async throws {
            let test = try await TestWindow(episodes: 2)
            defer { test.window.close() }
            await test.model.player.play(test.ref(2))
            let bar = NSHostingController(
                rootView: PlayerBar().environment(test.model).modelContainer(test.model.container))
            func size(_ width: CGFloat) -> CGSize { bar.sizeThatFits(in: CGSize(width: width, height: 500)) }
            let (narrow, wide) = (size(RootView.narrowestPage), size(840))
            #expect(narrow.width <= RootView.narrowestPage)
            #expect(wide.width <= 840)
            #expect(narrow.height > wide.height + 20, "\(narrow) \(wide)")
        }

        /// The bar is there during a search too, and what is opened from it takes the results' place.
        @Test("the title opens the episode and the name its show, also during a search", arguments: [true, false])
        func links(duringSearch: Bool) async throws {
            let test = try await TestWindow(episodes: 2)
            defer { test.window.close() }
            let model = test.model
            await model.player.play(test.ref(2))
            model.selection = .place(.home)
            for (title, route) in [(true, Route.episode(showID: test.showID, guid: "2")), (false, .show(test.showID))] {
                model.path = []
                model.search.text = duringSearch ? "Episode" : ""
                try await test.settle()
                try await test.click(try inBar(test, title: title))
                #expect(try await test.until { model.path == [route] }, "\(model.path)")
                // Still there once the window has caught up with the end of the search.
                try await Task.sleep(for: .milliseconds(200))
                #expect(model.path == [route])
                #expect(!model.search.isActive)
            }
        }
    }
}
