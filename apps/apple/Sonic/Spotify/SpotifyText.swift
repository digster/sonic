import Foundation
import SonicLibrary
import SonicModel
import SonicSpotify

/// Words of the Spotify import, shared by its pages.
enum SpotifyText {
    static func shows(_ count: Int) -> String { count == 1 ? "1 show" : "\(count.formatted()) shows" }
    static func episodes(_ count: Int) -> String { count == 1 ? "1 episode" : "\(count.formatted()) episodes" }

    /// What pressing Import will do: "Follows 38 shows and adds 118 episodes".
    static func plan(shows: Int, episodes: Int) -> String {
        switch (shows, episodes) {
        case (0, 0): "Nothing to import yet"
        case (_, 0): "Follows \(Self.shows(shows))"
        case (0, _): "Adds \(Self.episodes(episodes))"
        default: "Follows \(Self.shows(shows)) and adds \(Self.episodes(episodes))"
        }
    }

    static func reason(_ reason: ImportEpisode.Reason) -> String {
        switch reason {
        case .noFeed: "Its show has no feed"
        case .feedUnreadable(let why): "The feed could not be read. \(why)"
        case .notInFeed: "Not in the feed any more"
        }
    }

    /// The line under a show's name in the list: who it is by, or what it waits for.
    @MainActor
    static func status(of show: ImportShow) -> String {
        switch show.search {
        case .waiting: return "Waiting"
        case .searching: return "Looking for its feed…"
        case .done, .failed: break
        }
        switch show.choice {
        case .undecided: return "Waiting"
        case .noneFound:
            if case .failed(let reason) = show.search { return reason }
            return "No feed found"
        case .noneWanted: return "Without a feed"
        case .feed(let feed):
            if !feed.hasSameTitle, let title = feed.title { return "Found as “\(title)”" }
            if feed.isByAnother, let author = feed.author { return "Found, but by \(author)" }
            return feed.author ?? show.show.publisher ?? "Found"
        }
    }

    /// Everything that stays behind, for the clipboard: one line each.
    @MainActor
    static func leftBehind(_ session: SpotifyImport, _ summary: ImportSummary) -> String {
        var lines = summary.failures.map { "\($0.show.name): \($0.reason) (\($0.feedURL))" }
        lines += session.showsWithoutFeed.map { entry in
            "\(entry.show.name): no public feed" + (entry.show.url.map { " (\($0))" } ?? "")
        }
        lines += session.unmatchedEpisodes.compactMap { entry in
            guard case .unmatched(let reason) = entry.status else { return nil }
            return "\(entry.episode.show.name): \(entry.episode.name): \(Self.reason(reason))"
                + (entry.episode.url.map { " (\($0))" } ?? "")
        }
        return lines.joined(separator: "\n")
    }

    /// A release day, which is a day anywhere, so it is written in UTC.
    static func day(_ instant: Instant) -> String {
        var style = Date.FormatStyle.dateTime.day().month(.abbreviated).year()
        style.timeZone = .gmt
        return instant.date.formatted(style)
    }
}
