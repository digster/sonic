import Foundation

/// One stretch of listening to one episode, as history keeps it.
public struct ListeningStretch: Sendable, Equatable {
    public let episode: EpisodeRef
    /// Milliseconds since 1970.
    public let startedAt: Int64
    public let listenedSec: Int64
    public let completed: Bool

    public init(episode: EpisodeRef, startedAt: Int64, listenedSec: Int64, completed: Bool) {
        self.episode = episode
        self.startedAt = startedAt
        self.listenedSec = listenedSec
        self.completed = completed
    }
}

/// What was heard of one episode on one day.
public struct HeardEpisode: Sendable, Equatable {
    public let episode: EpisodeRef
    /// When it was last started that day.
    public internal(set) var lastStartedAt: Int64
    public internal(set) var listenedSec: Int64
    /// Whether its end was reached that day.
    public internal(set) var finished: Bool

    public init(episode: EpisodeRef, lastStartedAt: Int64, listenedSec: Int64, finished: Bool) {
        self.episode = episode
        self.lastStartedAt = lastStartedAt
        self.listenedSec = listenedSec
        self.finished = finished
    }
}

/// A day's listening, the episode started last first.
public struct ListeningDay: Sendable, Equatable, Identifiable {
    /// The moment the day began.
    public let start: Date
    public let episodes: [HeardEpisode]

    public var id: Date { start }
    public var listenedSec: Int64 { episodes.map(\.listenedSec).reduce(0, +) }

    public init(start: Date, episodes: [HeardEpisode]) {
        self.start = start
        self.episodes = episodes
    }

    /// The days of `stretches` (in any order) in the calendar's time zone, newest
    /// first. With `more` before them, the oldest day may be missing some and is
    /// left out, unless it is the only one. The rule and its cases are shared with
    /// the phone (fixtures/listening-days).
    public static func days(of stretches: [ListeningStretch], calendar: Calendar, more: Bool = false) -> [ListeningDay]
    {
        var heard: [Date: [EpisodeRef: HeardEpisode]] = [:]
        for stretch in stretches {
            let started = Instant(millisecondsSinceEpoch: stretch.startedAt).date
            let day = calendar.startOfDay(for: started)
            var episode =
                heard[day]?[stretch.episode]
                ?? HeardEpisode(
                    episode: stretch.episode, lastStartedAt: stretch.startedAt, listenedSec: 0, finished: false)
            episode.lastStartedAt = max(episode.lastStartedAt, stretch.startedAt)
            episode.listenedSec += stretch.listenedSec
            episode.finished = episode.finished || stretch.completed
            heard[day, default: [:]][stretch.episode] = episode
        }
        let days = heard.sorted { $0.key > $1.key }
            .map { ListeningDay(start: $0.key, episodes: $0.value.values.sorted(by: isBefore)) }
        return more && days.count > 1 ? days.dropLast() : days
    }

    /// The one started last first; for equal times by show id, then by key.
    private static func isBefore(_ lhs: HeardEpisode, _ rhs: HeardEpisode) -> Bool {
        if lhs.lastStartedAt != rhs.lastStartedAt { return lhs.lastStartedAt > rhs.lastStartedAt }
        let byShow = lhs.episode.showID.codePointCompare(rhs.episode.showID)
        return byShow != 0 ? byShow < 0 : lhs.episode.guid.codePointCompare(rhs.episode.guid) < 0
    }
}
