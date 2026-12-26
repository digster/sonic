import AppKit
import SonicLibrary
import SonicModel
import SwiftData
import Testing

@testable import Sonic

extension WindowTests {
    /// Titles lead to episodes and names to shows, wherever they are clicked.
    @MainActor
    @Suite("Titles and show names as links")
    struct PageLinkTests {
        /// The lists that hold episodes, and how each comes to hold one.
        nonisolated enum Place: CaseIterable {
            case home, upNext, saved, bookmarks, downloads, history, playlist, search

            /// The row the episode is in; before it are the names of sections.
            var row: Int {
                switch self {
                case .saved, .bookmarks, .downloads: 0
                default: 1
                }
            }
        }

        /// Opens the list with "Episode 1" in it.
        private func open(_ place: Place, _ test: TestWindow) async throws {
            let (model, library, ref) = (test.model, test.model.library, test.ref(1))
            switch place {
            case .home:
                try await library.saveProgress(ref, positionSec: 60, durationSec: 600, played: false)
                model.selection = .place(.home)
            case .upNext:
                model.playLast(ref)
                model.selection = .place(.upNext)
            case .saved:
                try await library.setSaved(ref, true)
                model.selection = .place(.saved)
            case .bookmarks:
                _ = try await library.addBookmark(at: 60, in: ref)
                model.selection = .place(.bookmarks)
            case .downloads:
                _ = await library.requestDownload(ref)
                model.selection = .place(.downloads)
            case .history:
                try await library.recordListening(ref, startedAt: .now(), listenedSec: 60, completed: false)
                model.selection = .place(.history)
            case .playlist:
                model.selection = .playlist(try await library.createPlaylist(named: "Commute", adding: [ref]))
            case .search:
                model.search.text = "Episode 1"
            }
            #expect(try await test.until { (test.list?.numberOfRows ?? 0) > place.row })
            try await test.settle()
        }

        private enum Line { case title, show }

        /// Clicks the episode's title, or the name of its show in the line below.
        private func click(_ line: Line, in place: Place, _ test: TestWindow) async throws {
            let list = try #require(test.list)
            let row = list.convert(list.rect(ofRow: place.row), to: nil)
            // The bookmarks' episodes are headers, which stand a little higher than their rows.
            let middle = row.midY + (place == .bookmarks ? 10 : 0)
            // The name starts after the mark for the episode's state, which can be a bar.
            try await test.click(
                NSPoint(x: row.minX + (line == .title ? 85 : 115), y: middle + (line == .title ? 9 : -9)))
            let start = ContinuousClock.now
            let opened = try await test.until { !test.model.path.isEmpty }
            Probe.say("\(opened ? "opened" : "LOST") \(place) \(line) after \(ContinuousClock.now - start)")
            // A row that is a link itself must not open its own page over that one.
            try await Task.sleep(for: .milliseconds(150))
        }

        @Test("a title opens the episode, a show's name the show, and nothing else", arguments: Place.allCases)
        func opens(place: Place) async throws {
            let test = try await TestWindow()
            defer { test.window.close() }
            try await open(place, test)
            try await click(.title, in: place, test)
            #expect(test.model.path == [.episode(showID: test.showID, guid: "1")])

            // Downloads say how far they are where the others name the show.
            guard place != .downloads else { return }
            test.model.path = []
            try await test.settle()
            try await click(.show, in: place, test)
            #expect(test.model.path == [.show(test.showID)])
            #expect(test.model.search.isActive == (place == .search), "results are left as they are")
        }

        @Test("a row is still selected by its title where clicks select", arguments: [Place.upNext, .playlist])
        func selects(place: Place) async throws {
            let test = try await TestWindow()
            defer { test.window.close() }
            try await open(place, test)
            let list = try #require(test.list)
            try await click(.title, in: place, test)
            #expect(try await test.until { list.selectedRowIndexes == [place.row] })
        }

        @Test("a show that is not followed opens as its feed has it, if the feed is known")
        func unfollowed() {
            func episode(isFollowed: Bool, feedURL: String?) -> EpisodeSummary? {
                let show = Show(showID: "s", feedURL: "https://a.example.com/feed", subscribedAt: 1, changedAt: 1)
                return EpisodeSummary(
                    ref: EpisodeRef(showID: "s", guid: "1"), episode: nil, show: isFollowed ? show : nil, progress: nil,
                    cached: EpisodeCache(title: "One", feedURL: feedURL))
            }
            #expect(episode(isFollowed: true, feedURL: nil)?.showRoute == .show("s"))
            #expect(
                episode(isFollowed: false, feedURL: "https://a.example.com/feed")?.showRoute
                    == .preview(ShowPreviewRequest(feedURL: "https://a.example.com/feed", listing: nil)))
            #expect(episode(isFollowed: false, feedURL: nil).map { $0.showRoute == nil } == true)
        }
    }
}
