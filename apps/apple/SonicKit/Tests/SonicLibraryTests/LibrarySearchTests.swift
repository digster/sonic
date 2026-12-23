import Foundation
import SonicModel
import SwiftData
import Testing

@testable import SonicLibrary

/// Searching the library over a real store; which words match what is
/// `EpisodeSearchTests`' to say.
@Suite("Searching the library")
struct LibrarySearchTests {
    let fixture: Fixture
    let baking: String
    let news: String

    init() async throws {
        fixture = try Fixture()
        let (bakingURL, newsURL) = ("https://a.example.com/feed", "https://b.example.com/feed")
        fixture.transport.serve(
            bakingURL,
            rss(
                title: "Our Daily Bread",
                items: [
                    Item("rye", daysAgo: 1, title: "Rye bread, slowly"), Item("old", daysAgo: 9, title: "Old bread"),
                ]))
        fixture.transport.serve(
            newsURL,
            rss(title: "The Daily", items: [Item("strike", daysAgo: 3, title: "Bread and circuses"), Item("b")]))
        guard case .followed(let baking, _) = await fixture.library.follow(bakingURL),
            case .followed(let news, _) = await fixture.library.follow(newsURL)
        else { throw CancellationError() }
        self.baking = baking
        self.news = news
    }

    private func guids(_ text: String, _ filter: EpisodeFilter = EpisodeFilter()) async -> [String] {
        await fixture.library.search.find(LibraryQuery(text: text, filter: filter)).episodes.map(\.guid)
    }

    @Test("episodes of every show are found, newest first, and shows by name and author")
    func find() async {
        let found = await fixture.library.search.find(LibraryQuery(text: "bread"))
        #expect(found.episodes.map(\.guid) == ["rye", "strike", "old"])
        #expect(found.showIDs == [baking])
        #expect(await fixture.library.search.find(LibraryQuery(text: "wren")).showIDs == [baking, news])
        #expect(await fixture.library.search.find(LibraryQuery(text: " ")).isEmpty)
    }

    @Test("what is followed, refreshed and unfollowed since is searched too")
    func changes() async throws {
        #expect(await guids("sourdough") == [])
        fixture.transport.answer(
            "https://a.example.com/feed",
            .success(
                .fetched(
                    FetchedFeed(
                        bytes: rss(title: "Our Daily Bread", items: [Item("new", title: "Sourdough")]),
                        finalURL: "https://a.example.com/feed"))))
        _ = await fixture.library.refresh(baking)
        #expect(await guids("sourdough") == ["new"])
        try await fixture.library.unfollow(baking)
        #expect(await guids("bread") == ["strike"])
    }

    @Test("filters read what is played, saved and on this Mac, as it is now")
    func filters() async throws {
        let rye = EpisodeRef(showID: baking, guid: "rye")
        #expect(await guids("bread", EpisodeFilter(listened: .inProgress)) == [])
        try await fixture.library.saveProgress(rye, positionSec: 60, durationSec: 2700, played: false)
        #expect(await guids("bread", EpisodeFilter(listened: .inProgress)) == ["rye"])
        #expect(await guids("bread", EpisodeFilter(listened: .unplayed)) == ["strike", "old"])
        try await fixture.library.setSaved(EpisodeRef(showID: news, guid: "strike"), true)
        #expect(await guids("bread", EpisodeFilter(saved: true)) == ["strike"])
        try fixture.write { context in
            for (guid, state) in [("rye", DownloadState.downloading), ("old", .done)] {
                context.insert(
                    Download(
                        showID: baking, episodeGuid: guid, url: "https://cdn.example.com/a.mp3", fileName: guid,
                        state: state.rawValue, requestedAt: 0, automatic: false))
            }
        }
        #expect(await guids("bread", EpisodeFilter(downloaded: true)) == ["old"])
        #expect(await guids("bread", EpisodeFilter(length: .medium)) == ["rye", "strike", "old"])
        #expect(await guids("bread", EpisodeFilter(length: .long)) == [])
    }

    @Test("moments come from notes, and from transcripts once they are on this Mac")
    func moments() async throws {
        let rye = EpisodeRef(showID: baking, guid: "rye")
        _ = try await fixture.library.addBookmark(at: 90, in: rye, note: "How sourdough rises")
        _ = try await fixture.library.addBookmark(at: 95, in: rye, note: "Something else")
        #expect(await fixture.library.search.find(LibraryQuery(text: "sourdough")).bookmarkIDs.count == 1)

        let paragraphs = [
            TranscriptParagraph(startMs: 0, speaker: nil, text: "Hello."),
            TranscriptParagraph(startMs: 4000, speaker: "Ada", text: "Sourdough, then."),
            TranscriptParagraph(startMs: 9000, speaker: nil, text: "More sourdough."),
        ]
        let store = fixture.library.store
        try await store.insertTranscript(rye, paragraphs: TranscriptCodec.encode(paragraphs))
        let found = await fixture.library.search.find(LibraryQuery(text: "sourdough"))
        #expect(found.transcripts == [TranscriptMoment(ref: rye, paragraph: paragraphs[1], index: 1, count: 2)])
        #expect(found.episodes.isEmpty)
        #expect(await fixture.library.search.find(LibraryQuery(text: "s")).bookmarkIDs.isEmpty)
    }
}

extension LibraryStore {
    /// A transcript as opening one leaves it.
    fileprivate func insertTranscript(_ ref: EpisodeRef, paragraphs: Data) throws {
        try saving {
            let row = EpisodeTranscript(showID: ref.showID, episodeGuid: ref.guid, url: "https://example.com/a.vtt")
            row.paragraphs = paragraphs
            modelContext.insert(row)
        }
    }
}
