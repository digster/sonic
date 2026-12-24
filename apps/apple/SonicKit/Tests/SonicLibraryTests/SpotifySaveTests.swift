import Foundation
import SonicModel
import SwiftData
import Testing

@testable import SonicLibrary

/// Which saved episodes Spotify is still to be told of; telling it is `SpotifySavesTests`'.
@Suite("Saved episodes for Spotify")
struct SpotifySaveTests {
    private func ref(_ guid: String) -> EpisodeRef { EpisodeRef(showID: "s", guid: guid) }

    /// An episode as sync brings it from the phone, with the details the phone kept of it.
    private func arrive(_ guid: String, savedAt: Int64?, in fixture: Fixture) throws {
        try fixture.write { context in
            let episode = SavedEpisode(showID: "s", episodeGuid: guid, savedAt: savedAt, changedAt: fixture.now)
            episode.title = "Episode \(guid)"
            episode.showTitle = "Copper Hour"
            episode.publishedAt = 1_000
            context.insert(episode)
        }
    }

    @Test("one that comes from the phone late is not missed, however old its stamp")
    func late() async throws {
        let fixture = try Fixture()
        let since = fixture.now
        fixture.clock.advance(minutes: 10)
        try arrive("mac", savedAt: fixture.now, in: fixture)
        try await fixture.library.record([SpotifySaveResult(ref: ref("mac"), spotifyID: "e1")])
        // Saved on the phone before that one, and synced after it.
        try arrive("phone", savedAt: since + 1, in: fixture)
        try arrive("before", savedAt: since - 1, in: fixture)
        try arrive("undated", savedAt: nil, in: fixture)
        #expect(
            try await fixture.library.unsentSaves(since: since) == [
                UnsentSave(
                    ref: ref("phone"), title: "Episode phone", showTitle: "Copper Hour",
                    publishedAt: Instant(millisecondsSinceEpoch: 1_000))
            ])
    }

    @Test("what Spotify was told is no change for Drive")
    func local() async throws {
        let fixture = try Fixture()
        let rung = fixture.library.store.syncedChanges.count
        try await fixture.library.record([SpotifySaveResult(ref: ref("a"), spotifyID: nil)])
        try await fixture.library.forgetSpotifySaves()
        #expect(fixture.library.store.syncedChanges.count == rung)
        #expect(try fixture.read { try $0.fetchCount(FetchDescriptor<SpotifySave>()) } == 0)
    }

    @Test("a library of version 7 opens with everything in it")
    func migration() throws {
        let store = FileManager.default.temporaryDirectory.appending(path: "sonic-v7-\(UUID().uuidString).store")
        defer { try? FileManager.default.removeItem(at: store) }
        do {
            let old = try ModelContainer.library(.file(store), schema: LibrarySchemaV7.self, migrationPlan: nil)
            let context = ModelContext(old)
            context.insert(SavedEpisode(showID: "s", episodeGuid: "a", savedAt: 1, changedAt: 1))
            context.insert(DigestRecord(showID: "s", episodeGuid: "a", changedAt: 1, recordJSON: "{}"))
            try context.save()
        }
        let context = ModelContext(try ModelContainer.library(.file(store)))
        #expect(try context.fetch(FetchDescriptor<SavedEpisode>()).map(\.episodeGuid) == ["a"])
        #expect(try context.fetchCount(FetchDescriptor<DigestRecord>()) == 1)
        #expect(try context.fetchCount(FetchDescriptor<SpotifySave>()) == 0)
    }
}
