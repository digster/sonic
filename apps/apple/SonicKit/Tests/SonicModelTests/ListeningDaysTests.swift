import Foundation
import SonicModel
import SonicTestSupport
import Testing

/// Every case in fixtures/listening-days; the phone runs the same ones.
@Suite("Listening history by day")
struct ListeningDaysTests {
    struct Case: Decodable, CustomTestStringConvertible {
        struct Stretch: Decodable {
            let podcastId: String
            let episodeGuid: String
            let startedAt: Int64
            let listenedSec: Int64
            let completed: Bool?
        }

        struct Day: Decodable {
            struct Episode: Decodable {
                let podcastId: String
                let episodeGuid: String
                let lastStartedAt: Int64
                let listenedSec: Int64
                let finished: Bool
            }

            let date: String
            let listenedSec: Int64
            let episodes: [Episode]
        }

        let name: String
        let timeZone: String
        let more: Bool
        let stretches: [Stretch]
        let days: [Day]

        var testDescription: String { name }
    }

    private struct File: Decodable { let cases: [Case] }

    static let cases: [Case] = {
        // A file that cannot be read gives no cases, which `hasCases` reports.
        guard let bytes = try? RepoRoot.bytes("fixtures/listening-days/cases.json"),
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
        let days = ListeningDay.days(
            of: given.stretches.map {
                ListeningStretch(
                    episode: EpisodeRef(showID: $0.podcastId, guid: $0.episodeGuid), startedAt: $0.startedAt,
                    listenedSec: $0.listenedSec, completed: $0.completed == true)
            }, calendar: calendar, more: given.more)
        let dates = days.map { day in
            let parts = calendar.dateComponents([.year, .month, .day], from: day.start)
            return String(format: "%04d-%02d-%02d", parts.year!, parts.month!, parts.day!)
        }
        #expect(dates == given.days.map(\.date))
        #expect(days.map(\.listenedSec) == given.days.map(\.listenedSec))
        #expect(
            days.map(\.episodes)
                == given.days.map { day in
                    day.episodes.map {
                        HeardEpisode(
                            episode: EpisodeRef(showID: $0.podcastId, guid: $0.episodeGuid),
                            lastStartedAt: $0.lastStartedAt, listenedSec: $0.listenedSec, finished: $0.finished)
                    }
                })
    }
}
