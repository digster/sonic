import Foundation
import SonicFeed
import SonicModel
import SonicTestSupport
import SwiftData
import Testing

@testable import SonicLibrary

/// People, support links and recommended shows, from the feed into the library.
@Suite("Credits")
struct CreditsTests {
    private let url = "https://feeds.example.com/people-and-support.xml"

    @Test("they are kept, an episode's own come first, and they go with the show")
    func kept() async throws {
        let fixture = try Fixture()
        let feed = try RepoRoot.bytes("fixtures/feeds/cases/people-and-support.xml")
        fixture.transport.serve(url, Array(feed))
        guard case .followed(let showID, _) = await fixture.library.follow(url) else {
            Issue.record("not followed")
            return
        }
        func credits(_ guid: String) throws -> Credits {
            let ref = EpisodeRef(showID: showID, guid: guid)
            return try fixture.read { try $0.fetch(FeedCredits.ofEpisode(ref)).credits(of: ref) }
        }
        let show = try fixture.read { try #require(try $0.fetch(FeedCredits.ofShow(showID)).first).credits }
        #expect(show.people.map(\.name) == ["Ada & Co", "Ben Example", "Cleo Example"])
        #expect(show.funding.map(\.text) == ["Support the show!", nil])
        #expect(show.recommended.map(\.title) == [nil, "Tin & Zinc"])
        #expect(try credits("sl-2").people.map(\.role) == ["host", "guest"])
        #expect(try credits("sl-2").funding.map(\.text) == ["Back this episode"])
        #expect(try credits("sl-1").people == show.people)

        // The same feed again is no change; one that says nothing takes them away.
        let before = fixture.library.store.syncedChanges.count
        _ = await fixture.library.refresh(showID)
        #expect(try credits("sl-2").people.count == 2)
        #expect(fixture.library.store.syncedChanges.count == before + 1)  // when it was checked
        let plain = String(decoding: feed, as: UTF8.self).replacing("podcast:person", with: "podcast:nobody")
        fixture.transport.answer(url, .success(.fetched(FetchedFeed(bytes: Array(plain.utf8), finalURL: url))))
        _ = await fixture.library.refresh(showID)
        #expect(try credits("sl-2").people.isEmpty)
        #expect(try credits("sl-2").funding.count == 1)

        try await fixture.library.unfollow(showID)
        #expect(try fixture.read { try $0.fetchCount(FetchDescriptor<FeedCredits>()) } == 0)
    }

    @Test("a show is named from the top of its feed")
    func head() async throws {
        let fixture = try Fixture()
        let top = #"<rss version="2.0"><channel><title>Copper</title>"#
        // Cut in the middle of an episode: the rest of the feed does not matter.
        fixture.transport.serve("https://a.example.com/", Array("\(top)\n<item>\n<title>One</ti".utf8))
        fixture.transport.serve("https://b.example.com/", Array("\(top)<itemised/></channel></rss>".utf8))
        for address in ["https://a.example.com/", "https://b.example.com/"] {
            guard case .preview(let preview) = await fixture.library.previewHead(address) else {
                Issue.record("\(address) not read")
                continue
            }
            #expect(preview.title == "Copper")
            #expect(preview.episodes.isEmpty)
        }
        guard case .failed = await fixture.library.previewHead("https://c.example.com/") else {
            Issue.record("a feed that is not there was read")
            return
        }
    }

    @Test("a version 5 store opens, and has none yet")
    func migrates() throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "credits-\(UUID().uuidString).store")
        defer { try? FileManager.default.removeItem(at: file) }
        do {
            let old = try ModelContainer.library(.file(file), schema: LibrarySchemaV5.self, migrationPlan: nil)
            let context = ModelContext(old)
            context.insert(Show(showID: "p", feedURL: url, subscribedAt: 0, changedAt: 7))
            try context.save()
        }
        let context = ModelContext(try ModelContainer.library(.file(file)))
        #expect(try context.fetch(FetchDescriptor<Show>()).map(\.changedAt) == [7])
        #expect(try context.fetchCount(FetchDescriptor<FeedCredits>()) == 0)
    }
}
