import Foundation
import SonicModel
import SonicTestSupport
import Testing

/// Every case in fixtures/episode-search; the phone runs the same ones.
@Suite("Searching episodes")
struct EpisodeSearchTests {
    struct EpisodesCase: Decodable, CustomTestStringConvertible {
        struct Filter: Decodable {
            let listened: String?
            let downloaded: Bool
            let saved: Bool
            let length: String?
        }

        struct Episode: Decodable {
            let podcastId: String
            let episodeGuid: String
            let title: String?
            let show: String?
            let listedAt: Int64
            let durationSec: Int64?
            let positionSec: Int64?
            let played: Bool?
            let downloaded: Bool
            let saved: Bool
        }

        let name: String
        let query: String
        let filter: Filter
        let episodes: [Episode]
        let found: [String]

        var testDescription: String { name }
    }

    struct MomentsCase: Decodable, CustomTestStringConvertible {
        struct Bookmark: Decodable {
            let id: String
            let note: String?
            let madeAt: Int64
        }

        struct Transcript: Decodable {
            struct Paragraph: Decodable {
                let speaker: String?
                let text: String
            }

            let podcastId: String
            let episodeGuid: String
            let listedAt: Int64
            let paragraphs: [Paragraph]
        }

        struct Found: Decodable, Equatable {
            let episodeGuid: String
            let paragraph: Int
            let count: Int
        }

        let name: String
        let query: String
        let bookmarks: [Bookmark]
        let transcripts: [Transcript]
        let foundBookmarks: [String]
        let foundTranscripts: [Found]

        var testDescription: String { name }
    }

    struct RecentCase: Decodable, CustomTestStringConvertible {
        let name: String
        let recent: [String]
        let searched: String
        let kept: [String]

        var testDescription: String { name }
    }

    struct ExcerptCase: Decodable, CustomTestStringConvertible {
        let name: String
        let query: String
        let text: String
        let excerpt: String

        var testDescription: String { name }
    }

    private struct File: Decodable {
        var excerpts: [ExcerptCase] = []
        var episodes: [EpisodesCase] = []
        var moments: [MomentsCase] = []
        var recent: [RecentCase] = []
    }

    // A file that cannot be read gives no cases, which `hasCases` reports.
    private static let file: File =
        (try? JSONDecoder().decode(File.self, from: Data(RepoRoot.bytes("fixtures/episode-search/cases.json"))))
        ?? File()
    static let episodesCases = file.episodes
    static let momentsCases = file.moments
    static let recentCases = file.recent
    static let excerptCases = file.excerpts

    @Test("the shared cases are there")
    func hasCases() {
        #expect(!Self.episodesCases.isEmpty && !Self.momentsCases.isEmpty && !Self.recentCases.isEmpty)
        #expect(!Self.excerptCases.isEmpty)
    }

    @Test("every shared case of episodes", arguments: episodesCases)
    func episodes(_ given: EpisodesCase) throws {
        let filter = EpisodeFilter(
            listened: try given.filter.listened.map { try #require(EpisodeFilter.Listened(rawValue: $0)) },
            downloaded: given.filter.downloaded, saved: given.filter.saved,
            length: try given.filter.length.map { try #require(EpisodeFilter.Length(rawValue: $0)) })
        let episodes = given.episodes.map {
            SearchableEpisode(
                ref: EpisodeRef(showID: $0.podcastId, guid: $0.episodeGuid), title: SearchText($0.title),
                show: SearchText($0.show), listedAt: $0.listedAt,
                facts: EpisodeFacts(
                    positionSec: $0.positionSec, durationSec: $0.durationSec, played: $0.played,
                    isDownloaded: $0.downloaded, isSaved: $0.saved))
        }
        let found = EpisodeSearch.find(SearchTerms(given.query), in: episodes, filter: filter)
        #expect(found.map(\.ref.guid) == given.found)
    }

    @Test("every shared case of moments", arguments: momentsCases)
    func moments(_ given: MomentsCase) {
        let terms = SearchTerms(given.query)
        let notes = given.bookmarks.map { MomentSearch.Note(id: $0.id, text: $0.note, madeAt: $0.madeAt) }
        #expect(MomentSearch.notes(terms, in: notes).map(\.id) == given.foundBookmarks)
        let transcripts = given.transcripts
            .sorted { $0.listedAt != $1.listedAt ? $0.listedAt > $1.listedAt : $0.episodeGuid < $1.episodeGuid }
            .compactMap { transcript in
                MomentSearch.transcript(terms, in: transcript.paragraphs.map { SearchText($0.text, $0.speaker) }).map {
                    MomentsCase.Found(episodeGuid: transcript.episodeGuid, paragraph: $0.paragraph, count: $0.count)
                }
            }
        #expect(transcripts == given.foundTranscripts)
    }

    @Test("every shared case of excerpts", arguments: excerptCases)
    func excerpts(_ given: ExcerptCase) {
        #expect(MomentSearch.excerpt(SearchTerms(given.query), of: given.text) == given.excerpt)
    }

    @Test("every shared case of recent searches", arguments: recentCases)
    func recent(_ given: RecentCase) {
        #expect(RecentSearches.adding(given.searched, to: given.recent) == given.kept)
    }
}
