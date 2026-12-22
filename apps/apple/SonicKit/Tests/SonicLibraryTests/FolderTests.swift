import Foundation
import SonicModel
import SwiftData
import Testing

@testable import SonicLibrary

/// Folders: a name on each show, so moving one is a change of the subscription.
/// The same cases as the phone's `FoldersTest`.
@Suite("Folders")
struct FolderTests {
    let fixture: Fixture

    init() throws { fixture = try Fixture() }

    /// Followed shows named by id, in the folders given, last changed long ago.
    private func follow(_ shows: KeyValuePairs<String, String?>) throws {
        try fixture.write { context in
            for (id, folder) in shows {
                let show = Show(showID: id, feedURL: "https://feeds.example.com/\(id)", subscribedAt: 1, changedAt: 1)
                show.title = "Show \(id)"
                show.folder = folder
                context.insert(show)
            }
        }
    }

    private func folders() throws -> [String: String?] {
        Dictionary(uniqueKeysWithValues: try fixture.shows().map { ($0.showID, $0.folder) })
    }

    /// The shows stamped as changed now.
    private func changed() throws -> Set<String> {
        Set(try fixture.shows().filter { $0.changedAt == fixture.clock.now().millisecondsSinceEpoch }.map(\.showID))
    }

    @Test("moving shows stamps the ones that move, and no others")
    func move() async throws {
        try follow(["a": "News", "b": nil, "c": nil])
        #expect(try await fixture.library.move(["a", "b"], toFolder: "news ") == "News")
        #expect(try folders() == ["a": "News", "b": "News", "c": nil])
        #expect(try changed() == ["b"])
        fixture.clock.advance(minutes: 1)
        #expect(try await fixture.library.move(["a", "c"], toFolder: nil) == nil)
        #expect(try folders() == ["a": nil, "b": "News", "c": nil])
        #expect(try changed() == ["a"])
    }

    @Test("a name that is none moves nothing")
    func noName() async throws {
        try follow(["a": "News"])
        #expect(try await fixture.library.move(["a"], toFolder: "  ") == nil)
        #expect(try await fixture.library.saveFolder("News", name: "", members: []) == nil)
        #expect(try folders() == ["a": "News"])
    }

    @Test("a folder is saved with exactly its shows")
    func save() async throws {
        try follow(["a": "News", "b": "News", "c": nil, "d": "Science"])
        #expect(
            try await fixture.library.saveFolder("News", name: "Daily  news", members: ["b", "c"]) == "Daily news")
        #expect(try folders() == ["a": nil, "b": "Daily news", "c": "Daily news", "d": "Science"])
    }

    @Test("a new folder leaves shows that are in none where they are")
    func saveNew() async throws {
        try follow(["a": nil, "b": "Science"])
        try await fixture.library.saveFolder(nil, name: "News", members: ["b"])
        #expect(try folders() == ["a": nil, "b": "News"])
        #expect(try changed() == ["b"])
    }

    @Test("renaming can change the case alone, and to another folder's name joins it")
    func rename() async throws {
        try follow(["a": "news", "b": "Science"])
        #expect(try await fixture.library.saveFolder("news", name: "News", members: ["a"]) == "News")
        #expect(try await fixture.library.saveFolder("News", name: "science", members: ["a"]) == "Science")
        #expect(try folders() == ["a": "Science", "b": "Science"])
    }

    @Test("removing a folder keeps its shows")
    func remove() async throws {
        try follow(["a": "News", "b": "Science"])
        try await fixture.library.removeFolder("News")
        #expect(try folders() == ["a": nil, "b": "Science"])
        #expect(try changed() == ["a"])
    }

    @Test("folders come first by name, whatever their case, then the shows in none")
    func shelved() throws {
        try follow(["a": "Sea", "b": "news", "c": nil, "d": "Sea"])
        let shelved = ShelvedShows(try fixture.shows().sorted { $0.showID < $1.showID })
        #expect(shelved.folders.map(\.name) == ["news", "Sea"])
        #expect(shelved.folders.last?.shows.map(\.showID) == ["a", "d"])
        #expect(shelved.loose.map(\.showID) == ["c"])
    }
}
