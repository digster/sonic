import Foundation
import SonicModel
import SonicTestSupport
import Testing

/// Every case in fixtures/bookmarks; the phone runs the same ones.
@Suite("Bookmarks by episode and as Markdown")
struct BookmarkedEpisodesTests {
    struct Case: Decodable, CustomTestStringConvertible {
        struct Bookmark: Decodable {
            let id: String
            let podcastId: String
            let episodeGuid: String
            let positionSec: Int64
            let note: String?
            let madeAt: Int64
            let title: String?
            let showTitle: String?
            let publishedAt: Int64?
        }

        let name: String
        let timeZone: String
        let bookmarks: [Bookmark]
        let order: [String]
        let markdown: [String]

        var testDescription: String { name }
    }

    private struct File: Decodable { let cases: [Case] }

    static let cases: [Case] = {
        // A file that cannot be read gives no cases, which `hasCases` reports.
        guard let bytes = try? RepoRoot.bytes("fixtures/bookmarks/cases.json"),
            let file = try? JSONDecoder().decode(File.self, from: Data(bytes))
        else { return [] }
        return file.cases
    }()

    @Test("the shared cases are there")
    func hasCases() {
        #expect(!Self.cases.isEmpty)
    }

    @Test("every shared case", arguments: cases)
    func shared(_ given: Case) throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: given.timeZone))
        let episodes = BookmarkedEpisode.episodes(
            of: given.bookmarks.map {
                BookmarkSummary(
                    id: $0.id, episode: EpisodeRef(showID: $0.podcastId, guid: $0.episodeGuid),
                    positionSec: $0.positionSec, note: $0.note, madeAt: $0.madeAt, title: $0.title,
                    showTitle: $0.showTitle, publishedAt: $0.publishedAt)
            })
        #expect(episodes.flatMap(\.bookmarks).map(\.id) == given.order)
        let markdown = BookmarkedEpisode.markdown(episodes, calendar: calendar)
        #expect(markdown.exactlyEquals(given.markdown.map { $0 + "\n" }.joined()))
    }
}
