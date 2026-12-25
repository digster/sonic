import AppKit
import SonicLibrary
import SonicModel
import SwiftUI
import Testing

@testable import Sonic

extension WindowTests {
    /// An episode's page has a few buttons, and one menu with everything else.
    @MainActor
    @Suite("The episode page's menu")
    struct EpisodePageTests {
        /// What the menu of "Episode 1" has in it. It is made without opening it: a menu open on
        /// the screen waits for a person, and a test would wait with it.
        private func items(_ test: TestWindow, isOnPage: Bool) -> [String] {
            let ref = test.ref(1)
            let menu = NSHostingMenu(
                rootView: WithEpisodes([ref]) { index in
                    if let episode = index.summary(ref) { EpisodeMenu(episode: episode, isOnPage: isOnPage) }
                }
                .environment(test.model)
                .modelContainer(test.model.container))
            menu.update()
            return menu.items.filter { !$0.isSeparatorItem }.map(\.title)
        }

        @Test("the menu holds every action the page has no button for, the summary's with them")
        func menu() async throws {
            let test = try await TestWindow()
            defer { test.window.close() }
            let (library, ref) = (test.model.library, test.ref(1))
            #expect(
                items(test, isOnPage: true)
                    == ["Play Next", "Play Last", "Add to Playlist", "Share…", "Mark as Played", "Summarize"])

            let spoken = [TranscriptParagraph(startMs: 0, speaker: nil, text: "Hello, bees.")]
            try await library.saveDigest(
                EpisodeDigest(audioMs: 1_000, summary: "Bees."), transcript: spoken, of: ref)
            try await library.setPlayed(ref, true)
            let withSummary = [
                "Play Next", "Play Last", "Add to Playlist", "Transcript", "Share…", "Mark as Unplayed",
                "Summarize Again", "Remove Summary",
            ]
            #expect(try await test.until { items(test, isOnPage: true) == withSummary })
        }

        @Test("in a list, where there are no buttons, the menu also plays, saves and downloads")
        func contextMenu() async throws {
            let test = try await TestWindow()
            defer { test.window.close() }
            #expect(
                items(test, isOnPage: false) == [
                    "Play", "Play Next", "Play Last", "Save", "Add to Playlist", "Download", "Share…",
                    "Mark as Played", "Summarize",
                ])
        }

        @Test("a summary on the page has no menu of its own")
        func oneMenu() async throws {
            let test = try await TestWindow()
            defer { test.window.close() }
            try await test.model.library.saveDigest(
                EpisodeDigest(audioMs: 1_000, summary: "Bees."), transcript: [], of: test.ref(1))
            test.model.openEpisodePage(test.ref(1))
            try await test.settle()
            // The page's menu has a border, which SwiftUI draws itself; one without is AppKit's,
            // as the sidebar's own is, which sorts its lists.
            let sidebar = try #require(test.views(NSSplitView.self).first?.arrangedSubviews.first)
            #expect(test.views(NSPopUpButton.self).filter { !$0.isDescendant(of: sidebar) }.isEmpty)
        }
    }
}
