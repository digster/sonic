import AppKit
import SonicLibrary
import SwiftData
import Testing

@testable import Sonic

extension WindowTests {
    @MainActor
    @Suite("The sidebar")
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

        @Test("a show's row is as high with a publisher under its name as without")
        func rowHeight() async throws {
            let test = try await TestWindow()
            defer { test.window.close() }
            let context = ModelContext(test.model.container)
            for author in [nil, "", "Wren Audio"] as [String?] {
                let id = "by-\(author ?? "nobody")"
                let show = Show(showID: id, feedURL: "https://e.com/\(id)", subscribedAt: 1, changedAt: 1)
                show.title = "Night Owls"
                show.author = author
                context.insert(show)
            }
            try context.save()
            try await test.settle()
            let list = try #require(test.views(NSTableView.self).min { $0.frame.width < $1.frame.width })
            // The shows come last: "Copper Hour", which has no publisher, and these three.
            let heights = (list.numberOfRows - 4..<list.numberOfRows).map { list.rect(ofRow: $0).height }
            #expect(heights == Array(repeating: ArtworkSize.sidebar + 8, count: 4))
        }

        @Test("a folder's row is as high as the shows' it is among")
        func folderHeight() async throws {
            let test = try await TestWindow()
            defer { test.window.close() }
            let context = ModelContext(test.model.container)
            // Followed after "Copper Hour", and long before it.
            for (id, followed) in [("late", Int64.max), ("early", 1)] {
                let show = Show(showID: id, feedURL: "https://e.com/\(id)", subscribedAt: followed, changedAt: 1)
                show.folder = "Folder \(id)"
                context.insert(show)
            }
            try context.save()
            try await test.settle()
            let list = try #require(test.views(NSTableView.self).min { $0.frame.width < $1.frame.width })
            // One folder on each side of the show; both are closed.
            let heights = (list.numberOfRows - 3..<list.numberOfRows).map { list.rect(ofRow: $0).height }
            #expect(heights == Array(repeating: ArtworkSize.sidebar + 8, count: 3))
        }
    }
}
