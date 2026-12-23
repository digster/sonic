import Foundation
import SonicModel
import SonicTestSupport
import Testing

/// Every case in fixtures/listening-stats; the phone runs the same ones.
@Suite("Listening stats")
struct ListeningStatsTests {
    struct Case: Decodable, CustomTestStringConvertible {
        struct Stretch: Decodable {
            let podcastId: String
            let episodeGuid: String
            let startedAt: Int64
            let listenedSec: Int64
            let completed: Bool
        }

        struct Bar: Decodable, Equatable {
            let start: String
            let listenedSec: Int64
        }

        struct Show: Decodable, Equatable {
            let podcastId: String
            let listenedSec: Int64
        }

        let name: String
        let timeZone: String
        let firstWeekday: Int
        let period: String
        let on: String
        let stretches: [Stretch]
        let listenedSec: Int64
        let episodes: Int
        let finished: Int
        let hasEarlier: Bool
        let bars: [Bar]
        let shows: [Show]

        var testDescription: String { name }
    }

    private struct File: Decodable { let cases: [Case] }

    // A file that cannot be read gives no cases, which `hasCases` reports.
    static let cases: [Case] =
        (try? JSONDecoder().decode(File.self, from: Data(RepoRoot.bytes("fixtures/listening-stats/cases.json"))))?
        .cases ?? []

    @Test("the shared cases are there")
    func hasCases() {
        #expect(!Self.cases.isEmpty)
    }

    @Test("every shared case", arguments: cases)
    func shared(_ given: Case) throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: given.timeZone))
        // 1 is Monday in the cases, and Sunday in Foundation.
        calendar.firstWeekday = given.firstWeekday % 7 + 1
        func day(_ date: Date) -> String {
            let parts = calendar.dateComponents([.year, .month, .day], from: date)
            return String(format: "%04d-%02d-%02d", parts.year!, parts.month!, parts.day!)
        }
        let parts = given.on.split(separator: "-").compactMap { Int($0) }
        let on = try #require(
            calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: 15)))
        let stats = ListeningStats(
            of: given.stretches.map {
                ListeningStretch(
                    episode: EpisodeRef(showID: $0.podcastId, guid: $0.episodeGuid), startedAt: $0.startedAt,
                    listenedSec: $0.listenedSec, completed: $0.completed)
            }, period: try #require(StatsPeriod(rawValue: given.period)), on: on, calendar: calendar)
        #expect(stats.bars.map { Case.Bar(start: day($0.start), listenedSec: $0.listenedSec) } == given.bars)
        #expect(stats.shows.map { Case.Show(podcastId: $0.showID, listenedSec: $0.listenedSec) } == given.shows)
        #expect(stats.listenedSec == given.listenedSec)
        #expect(stats.episodes == given.episodes)
        #expect(stats.finished == given.finished)
        #expect(stats.hasEarlier == given.hasEarlier)
    }
}
