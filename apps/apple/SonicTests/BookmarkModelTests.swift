import Foundation
import SonicLibrary
import SonicModel
import SwiftData
import Testing

@testable import Sonic

/// What the window does around bookmarks; the rules are SonicKit's (`BookmarkTests`).
@MainActor
@Suite("Bookmarks in the app")
struct BookmarkModelTests {
    let model = AppModel.preview()
    let ref = EpisodeRef(showID: "s", guid: "e")

    private func bookmarks() throws -> [Bookmark] {
        try ModelContext(model.container).fetch(Bookmark.ofEpisode(ref))
    }

    /// Waits for what a call left running.
    private func until(_ condition: () throws -> Bool) async throws {
        for _ in 0..<200 where try !condition() { try await Task.sleep(for: .milliseconds(10)) }
        #expect(try condition())
    }

    @Test("with nothing in the player there is no moment to bookmark")
    func nothingPlaying() {
        model.bookmarkThisMoment()
        #expect(model.bookmarkRequest == nil)
    }

    @Test("saving makes a new bookmark, or changes the one the sheet was opened for")
    func save() async throws {
        model.save(BookmarkRequest(ref: ref, positionSec: 754), note: "Wire")
        try await until { try bookmarks().count == 1 }
        let made = try #require(try bookmarks().first)
        #expect(made.positionSec == 754 && made.note == "Wire")

        let request = BookmarkRequest(made.summary(nil))
        #expect(request.bookmarkID == made.bookmarkID && request.note == "Wire" && request.positionSec == 754)
        model.save(request, note: "Bent wire")
        try await until { try bookmarks().first?.note == "Bent wire" }
        #expect(try bookmarks().count == 1)

        model.removeBookmark(made.bookmarkID)
        try await until { try bookmarks().isEmpty }
    }

    @Test("an export is a Markdown file")
    func exportType() {
        #expect(MarkdownFile.type.preferredFilenameExtension == "md" || MarkdownFile.type.conforms(to: .plainText))
    }
}
