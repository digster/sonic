import AppKit
import Testing

@testable import Sonic

/// The player bar and the pages over it.
@MainActor
@Suite("The player bar in the window", .serialized)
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
}
