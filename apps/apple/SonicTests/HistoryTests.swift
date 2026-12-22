import Foundation
import SonicModel
import Testing

@testable import Sonic

/// What the History page says of a day and of an episode heard that day.
@Suite("History in the app")
struct HistoryTests {
    private let calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Toronto")!
        return calendar
    }()

    private func day(_ year: Int, _ month: Int, _ day: Int) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day))!
    }

    @Test("days are named as they are near or far")
    func names() {
        let now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 22, hour: 0, minute: 5))!
        let locale = Locale(identifier: "en_CA")
        let name = { (date: Date) in HistoryText.name(of: date, calendar: calendar, now: now, locale: locale) }
        #expect(name(day(2026, 12, 22)) == "Today")
        #expect(name(day(2026, 12, 21)) == "Yesterday")
        #expect(name(day(2026, 12, 14)).contains("Monday") && !name(day(2026, 12, 14)).contains("2026"))
        #expect(name(day(2025, 12, 31)).contains("2025"))
    }

    @Test("an episode's row says how long, and that it was finished")
    func note() {
        let ref = EpisodeRef(showID: "a", guid: "1")
        let finished = HistoryText.note(
            for: HeardEpisode(episode: ref, lastStartedAt: 0, listenedSec: 1920, finished: true))
        #expect(finished.hasSuffix("32 min · finished"))
        let part = HistoryText.note(for: HeardEpisode(episode: ref, lastStartedAt: 0, listenedSec: 45, finished: false))
        #expect(part.hasSuffix("45 s"))
    }

    @Test("an episode heard on two days has two rows")
    func rows() {
        let heard = HeardEpisode(
            episode: EpisodeRef(showID: "a", guid: "1"), lastStartedAt: 0, listenedSec: 1, finished: false)
        let ids = [day(2026, 12, 21), day(2026, 12, 22)].flatMap { start in
            HistoryRows.rows(of: ListeningDay(start: start, episodes: [heard])).map(\.id)
        }
        #expect(Set(ids).count == 2)
    }
}
