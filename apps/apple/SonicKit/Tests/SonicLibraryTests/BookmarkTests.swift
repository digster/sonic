import Foundation
import SonicModel
import SwiftData
import Testing

@testable import SonicLibrary

/// Bookmarks: what making, changing and removing one writes, and what is left
/// when its show goes. The same cases as the phone's `BookmarkRepositoryTest`.
@Suite("Bookmarks")
struct BookmarkTests {
    let fixture: Fixture
    let ref: EpisodeRef

    init() async throws {
        fixture = try Fixture()
        fixture.transport.serve("https://feeds.example.com/a.xml", rss(items: [Item("a-1")]))
        guard case .followed(let showID, _) = await fixture.library.follow("https://feeds.example.com/a.xml") else {
            throw CancellationError()
        }
        ref = EpisodeRef(showID: showID, guid: "a-1")
    }

    private func bookmarks(_ descriptor: FetchDescriptor<Bookmark> = FetchDescriptor()) throws -> [Bookmark] {
        try fixture.read { try $0.fetch(descriptor) }
    }

    @Test("an episode's bookmarks come from its start to its end, however many at one second")
    func order() async throws {
        try await fixture.library.addBookmark(at: 90, in: ref, note: "later")
        fixture.clock.advance(minutes: 1)
        try await fixture.library.addBookmark(at: 30, in: ref, note: "  first \n")
        fixture.clock.advance(minutes: 1)
        try await fixture.library.addBookmark(at: 30, in: ref, note: "second")
        try await fixture.library.addBookmark(at: 1, in: EpisodeRef(showID: ref.showID, guid: "other"))
        #expect(try bookmarks(Bookmark.ofEpisode(ref)).map(\.note) == ["first", "second", "later"])
    }

    @Test("a note is changed, taken away, and left alone when it is the same")
    func notes() async throws {
        let made = fixture.clock.now().millisecondsSinceEpoch
        let id = try await fixture.library.addBookmark(at: 30, in: ref, note: "Wire")
        fixture.clock.advance(minutes: 1)
        try await fixture.library.setNote(" Wire ", ofBookmark: id)
        #expect(try bookmarks().first?.changedAt == made)
        try await fixture.library.setNote("Bent wire", ofBookmark: id)
        let changed = try #require(try bookmarks().first)
        #expect(changed.note == "Bent wire" && changed.changedAt == made + 60_000 && changed.createdAt == made)
        try await fixture.library.setNote(" ", ofBookmark: id)
        #expect(try bookmarks().first?.note == nil)
    }

    @Test("a removed bookmark leaves a marker, and one that is gone leaves none")
    func remove() async throws {
        let id = try await fixture.library.addBookmark(at: 30, in: ref)
        try await fixture.library.removeBookmark(id)
        try await fixture.library.removeBookmark("not there")
        #expect(try bookmarks().isEmpty)
        #expect(try fixture.removals().map { [$0.kind, $0.key1] } == [["bookmarks", id]])
    }

    @Test("making, changing and removing one are each a change to send")
    func changes() async throws {
        let bell = fixture.library.store.syncedChanges
        var heard = bell.count
        func isHeard() -> Bool {
            defer { heard = bell.count }
            return bell.count > heard
        }
        let id = try await fixture.library.addBookmark(at: 30, in: ref)
        #expect(isHeard())
        try await fixture.library.setNote("Wire", ofBookmark: id)
        #expect(isHeard())
        try await fixture.library.removeBookmark(id)
        #expect(isHeard())
        try await fixture.library.removeBookmark(id)
        #expect(!isHeard())
    }

    @Test("once its show is unfollowed a bookmark still names its episode, which still plays")
    func unfollowed() async throws {
        try await fixture.library.addBookmark(at: 30, in: ref)
        try await fixture.library.unfollow(ref.showID)
        let bookmark = try #require(try bookmarks().first)
        #expect(bookmark.title == "Episode a-1" && bookmark.showTitle == "Copper Hour")
        #expect(await fixture.library.playable(ref)?.audioURL.absoluteString == "https://cdn.example.com/a-1.mp3")
        let index = EpisodeIndex(
            episodes: [], shows: [], progress: [], items: [], saved: [], bookmarks: try bookmarks())
        #expect(index.summary(ref)?.title == "Episode a-1")
    }

    @Test("a note longer than the format takes is cut")
    func longNote() {
        let cut = BookmarkNote.cleaned(String(repeating: "🎧", count: BookmarkNote.maxLength + 5))
        #expect(cut?.unicodeScalars.count == BookmarkNote.maxLength)
        #expect(BookmarkNote.cleaned(" \n") == nil && BookmarkNote.cleaned(nil) == nil)
    }

    @Test("a library of version 3 opens with its saved episodes and room for bookmarks")
    func migration() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "sonic-migration-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = folder.appending(path: "Sonic.store")
        do {
            let v3 = try ModelContainer.library(.file(store), schema: LibrarySchemaV3.self, migrationPlan: nil)
            let context = ModelContext(v3)
            context.insert(SavedEpisode(showID: "s", episodeGuid: "e", savedAt: 1, changedAt: 1))
            try context.save()
        }
        let context = ModelContext(try ModelContainer.library(.file(store)))
        #expect(try context.fetch(FetchDescriptor<SavedEpisode>()).map(\.episodeGuid) == ["e"])
        context.insert(
            Bookmark(bookmarkID: "b", showID: "s", episodeGuid: "e", positionSec: 1, createdAt: 1, changedAt: 1))
        try context.save()
        #expect(try context.fetch(FetchDescriptor<Bookmark>()).count == 1)
    }
}
