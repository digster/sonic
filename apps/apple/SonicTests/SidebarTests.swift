import AppKit
import Testing

@testable import Sonic

extension WindowTests {
    /// The sidebar's divider, dragged as a person would.
    @MainActor
    @Suite("The sidebar's width")
    struct SidebarTests {
        @Test(
            "it can be made wide enough for long names, and never crowds out the page", arguments: [1100.0, 860, 800])
        func width(window: Double) async throws {
            let test = try await TestWindow(episodes: 2)
            defer { test.window.close() }
            test.window.setContentSize(NSSize(width: window, height: 600))
            test.model.openEpisodePage(test.ref(1))
            try await test.settle()
            let split = try #require(test.views(NSSplitView.self).first)
            let sidebar = try #require(split.arrangedSubviews.first)

            split.setPosition(1000, ofDividerAt: 0)
            try await test.settle()
            let widest = min(480, window - RootView.narrowestPage)
            #expect(abs(sidebar.frame.width - widest) < 2)

            split.setPosition(210, ofDividerAt: 0)
            try await test.settle()
            #expect(abs(sidebar.frame.width - 210) < 2)
        }
    }
}
