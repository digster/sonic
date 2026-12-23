import Foundation

/// What the stats are of.
public enum StatsPeriod: String, Sendable, CaseIterable {
    case week, month, year, all
}

/// Listening added up over a period. The rules and their cases are shared with the
/// phone (fixtures/listening-stats).
public struct ListeningStats: Sendable, Equatable {
    public struct Bar: Sendable, Equatable, Identifiable {
        /// The moment its first day began.
        public let start: Date
        public let listenedSec: Int64

        public var id: Date { start }

        public init(start: Date, listenedSec: Int64) {
            self.start = start
            self.listenedSec = listenedSec
        }
    }

    public struct ShowTime: Sendable, Equatable {
        public let showID: String
        public let listenedSec: Int64

        public init(showID: String, listenedSec: Int64) {
            self.showID = showID
            self.listenedSec = listenedSec
        }
    }

    /// The period's parts, in order: days, months or years. Those with nothing are there too.
    public let bars: [Bar]
    /// The most time first.
    public let shows: [ShowTime]
    /// How many different episodes were heard, and how many of them to the end.
    public let episodes: Int
    public let finished: Int
    /// Whether anything was heard before the period.
    public let hasEarlier: Bool

    public var listenedSec: Int64 { bars.map(\.listenedSec).reduce(0, +) }

    /// The stats of the `period` that `on` is in. The calendar gives the time zone and
    /// the day a week starts on.
    public init(of stretches: [ListeningStretch], period: StatsPeriod, on: Date, calendar: Calendar) {
        let heard = stretches.map { ($0, Instant(millisecondsSinceEpoch: $0.startedAt).date) }
        let starts = Self.starts(period, on: on, firstHeard: heard.map(\.1).min(), calendar)
        guard let first = starts.first, let last = starts.last,
            let end = calendar.date(byAdding: period.unit, value: 1, to: last)
        else {
            (bars, shows, episodes, finished, hasEarlier) = ([], [], 0, 0, false)
            return
        }
        var perBar = Array(repeating: Int64(0), count: starts.count)
        var perShow: [ExactString: Int64] = [:]
        var (episodes, finished) = (Set<EpisodeRef>(), Set<EpisodeRef>())
        var hasEarlier = false
        for (stretch, started) in heard {
            guard started >= first else {
                hasEarlier = true
                continue
            }
            guard started < end, let bar = starts.lastIndex(where: { $0 <= started }) else { continue }
            perBar[bar] += stretch.listenedSec
            perShow[ExactString(stretch.episode.showID), default: 0] += stretch.listenedSec
            episodes.insert(stretch.episode)
            if stretch.completed { finished.insert(stretch.episode) }
        }
        bars = zip(starts, perBar).map { Bar(start: $0, listenedSec: $1) }
        shows = perShow.map { ShowTime(showID: $0.key.value, listenedSec: $0.value) }
            .sorted {
                $0.listenedSec != $1.listenedSec
                    ? $0.listenedSec > $1.listenedSec : $0.showID.codePointCompare($1.showID) < 0
            }
        self.episodes = episodes.count
        self.finished = finished.count
        self.hasEarlier = hasEarlier
    }

    /// Where the period's parts start.
    private static func starts(_ period: StatsPeriod, on: Date, firstHeard: Date?, _ calendar: Calendar) -> [Date] {
        let whole: DateInterval?
        switch period {
        case .week: whole = calendar.dateInterval(of: .weekOfYear, for: on)
        case .month: whole = calendar.dateInterval(of: .month, for: on)
        case .year: whole = calendar.dateInterval(of: .year, for: on)
        case .all:
            guard let firstHeard, let this = calendar.dateInterval(of: .year, for: on),
                let start = calendar.dateInterval(of: .year, for: min(firstHeard, on))?.start
            else { return [] }
            whole = DateInterval(start: start, end: this.end)
        }
        guard let whole else { return [] }
        var starts: [Date] = []
        var start = whole.start
        while start < whole.end {
            starts.append(start)
            // By the calendar: a day is not always 24 hours long.
            guard let next = calendar.date(byAdding: period.unit, value: 1, to: start) else { break }
            start = calendar.startOfDay(for: next)
        }
        return starts
    }
}

extension StatsPeriod {
    /// What a bar stands for.
    public var unit: Calendar.Component {
        switch self {
        case .week, .month: .day
        case .year: .month
        case .all: .year
        }
    }
}
