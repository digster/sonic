import Foundation
import Testing

@testable import SonicLibrary

/// A plain episode for grouping tests.
private struct Row: GroupableEpisode, Equatable {
    let showID: String
    let guid: String
    let publishedAt: Int64?
    var state: EpisodeState = .unplayed
}

@Suite("Lists: state, groups and formatting")
struct PresentationTests {
    @Test("an episode's state comes from its progress")
    func states() {
        #expect(EpisodeState(positionSec: nil, durationSec: nil, played: nil) == .unplayed)
        #expect(EpisodeState(positionSec: 0, durationSec: 100, played: false) == .unplayed)
        #expect(
            EpisodeState(positionSec: 30, durationSec: 100, played: false)
                == .inProgress(positionSec: 30, durationSec: 100))
        #expect(EpisodeState(positionSec: 30, durationSec: 100, played: true) == .played)
        #expect(EpisodeState.inProgress(positionSec: 25, durationSec: 100).fraction == 0.25)
        #expect(EpisodeState.inProgress(positionSec: 250, durationSec: 100).fraction == 1)
        #expect(EpisodeState.inProgress(positionSec: 25, durationSec: nil).fraction == 0)
    }

    @Test("recent episodes group by show, in the order of each show's newest episode")
    func groups() {
        let rows = [
            Row(showID: "b", guid: "b3", publishedAt: 30),
            Row(showID: "a", guid: "a2", publishedAt: 20, state: .played),
            Row(showID: "b", guid: "b1", publishedAt: 10, state: .inProgress(positionSec: 5, durationSec: 60)),
            Row(showID: "a", guid: "a0", publishedAt: nil),
        ]
        let groups = ShowGroups.group(rows)
        #expect(groups.map(\.showID) == ["b", "a"])
        #expect(groups[0].episodes.map(\.guid) == ["b3", "b1"])
        #expect(groups[1].episodes.map(\.guid) == ["a2", "a0"])
        #expect(groups.map(\.unplayed) == [1, 1])
        #expect(groups.map(\.latestAt) == [30, 20])
        #expect(ShowGroups.group([Row]()).isEmpty)
    }

    @Test("show ids group exactly, as written")
    func exactKeys() {
        // "é" written as one scalar and as "e" + a combining accent are two ids.
        let groups = ShowGroups.group([
            Row(showID: "caf\u{E9}", guid: "1", publishedAt: 2), Row(showID: "cafe\u{301}", guid: "2", publishedAt: 1),
        ])
        #expect(groups.count == 2)
    }

    @Test("lengths read as the phone writes them")
    func durations() {
        #expect(Formatting.duration(nil) == nil)
        #expect(Formatting.duration(0) == nil)
        #expect(Formatting.duration(45) == "45 s")
        #expect(Formatting.duration(2640) == "44 min")
        #expect(Formatting.duration(3600) == "1 h")
        #expect(Formatting.duration(3900) == "1 h 5 min")
        #expect(Formatting.remaining(positionSec: 600, durationSec: 1320) == "12 min left")
        #expect(Formatting.remaining(positionSec: 600, durationSec: nil) == nil)
    }

    @Test("dates leave out the year within the current year")
    func dates() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "UTC"))
        let locale = Locale(identifier: "en_GB")
        let now = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 19)))
        let thisYear = Int64(
            try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 4))).timeIntervalSince1970
                * 1000)
        let lastYear = Int64(
            try #require(calendar.date(from: DateComponents(year: 2025, month: 12, day: 4))).timeIntervalSince1970
                * 1000)
        #expect(Formatting.date(thisYear, now: now, calendar: calendar, locale: locale) == "4 Dec")
        #expect(Formatting.date(lastYear, now: now, calendar: calendar, locale: locale) == "4 Dec 2025")
        #expect(Formatting.date(nil) == nil)
    }
}
