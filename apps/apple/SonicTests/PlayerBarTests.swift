import AppKit
import Testing

@testable import Sonic

extension WindowTests {
    /// The player bar and the pages over it.
    @MainActor
    @Suite("The player bar in the window")
    struct PlayerBarTests {
        /// How far above the window's bottom edge a page's last line comes to rest,
        /// for the sidebar and for the page: where its scroll view ends, and what that keeps clear.
        private func floors(_ test: TestWindow) -> [CGFloat] {
            test.views(NSScrollView.self)
                .filter { $0.frame.height > 200 }
                .map { $0.convert($0.bounds, to: nil).minY + $0.contentInsets.bottom }
        }

        @Test("a page scrolls until its last line is above the bar", arguments: [true, false])
        func room(onEpisodePage: Bool) async throws {
            let notes = (1...80).map { "<p>Line \($0)</p>" }.joined()
            let test = try await TestWindow(episodes: 40, notes: notes)
            defer { test.window.close() }
            // An episode's page is a `ScrollView`, and a show's a `List`.
            if onEpisodePage { test.model.openEpisodePage(test.ref(1)) }
            #expect(try await test.until { floors(test).count >= 2 })
            #expect(floors(test).allSatisfy { $0 < 1 }, "with nothing in the player, pages reach the edge")

            await test.model.player.play(test.ref(2))
            #expect(try await test.until { floors(test).allSatisfy { $0 > 40 } }, "\(floors(test))")
            #expect(floors(test).count >= 2)
        }

        /// The bar is there during a search too, and what is opened from it takes the results' place.
        @Test("the title opens the episode and the name its show, also during a search", arguments: [true, false])
        func links(duringSearch: Bool) async throws {
            let test = try await TestWindow(episodes: 2)
            defer { test.window.close() }
            let model = test.model
            await model.player.play(test.ref(2))
            model.selection = .place(.home)
            // The middle of the bar, right of the picture: the title is over the name.
            for (y, route) in [(43.0, Route.episode(showID: test.showID, guid: "2")), (28, .show(test.showID))] {
                model.path = []
                model.search.text = duringSearch ? "Episode" : ""
                try await test.settle()
                try await test.click(NSPoint(x: 100, y: y))
                #expect(try await test.until { model.path == [route] }, "\(model.path)")
                // Still there once the window has caught up with the end of the search.
                try await Task.sleep(for: .milliseconds(200))
                #expect(model.path == [route])
                #expect(!model.search.isActive)
            }
        }
    }
}
