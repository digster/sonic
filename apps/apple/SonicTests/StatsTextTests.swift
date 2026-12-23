import Foundation
import SonicModel
import Testing

@testable import Sonic

/// Words and lines of the stats page; the sums are SonicModel's.
@MainActor
@Suite("Stats page")
struct StatsTextTests {
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/London")!
        calendar.firstWeekday = 2
        return calendar
    }()
    private let locale = Locale(identifier: "en_GB")

    private func stats(_ period: StatsPeriod, on: Date) -> ListeningStats {
        ListeningStats(of: [], period: period, on: on, calendar: calendar)
    }

    @Test("a period and its parts are named in the language's own order")
    func names() throws {
        let on = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 23, hour: 12)))
        func name(_ period: StatsPeriod) -> String {
            StatsText.name(of: stats(period, on: on), period, on: on, calendar: calendar, locale: locale)
        }
        #expect(name(.week).contains("21") && name(.week).contains("27") && name(.week).contains("Dec"))
        #expect(name(.month) == "December 2026")
        #expect(name(.year) == "2026")
        let day = try #require(stats(.week, on: on).bars.first)
        #expect(StatsText.name(of: day, in: .week, calendar: calendar, locale: locale) == "Monday 21 December")
        let month = try #require(stats(.year, on: on).bars.last)
        #expect(StatsText.name(of: month, in: .year, calendar: calendar, locale: locale) == "December 2026")
    }

    @Test("the lines of the chart are at round times, three at most")
    func lines() {
        #expect(StatsChart.gridStep(0) == 300)
        #expect(StatsChart.gridStep(900) == 300)
        #expect(StatsChart.gridStep(901) == 600)
        #expect(StatsChart.gridStep(3 * 3600 + 1) == 7200)
        for most: Int64 in [50, 5_000, 50_000, 500_000, 5_000_000, 50_000_000] {
            #expect(most <= 3 * StatsChart.gridStep(most))
        }
    }
}
