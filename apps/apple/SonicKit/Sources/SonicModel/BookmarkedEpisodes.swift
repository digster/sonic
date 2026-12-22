import Foundation

/// A bookmark as lists and the export need it.
public struct BookmarkSummary: Sendable, Equatable, Identifiable {
    public let id: String
    public let episode: EpisodeRef
    public let positionSec: Int64
    public let note: String?
    /// When it was made, in milliseconds since 1970.
    public let madeAt: Int64
    public let title: String?
    public let showTitle: String?
    public let publishedAt: Int64?

    public init(
        id: String, episode: EpisodeRef, positionSec: Int64, note: String?, madeAt: Int64, title: String?,
        showTitle: String?, publishedAt: Int64?
    ) {
        self.id = id
        self.episode = episode
        self.positionSec = positionSec
        self.note = note
        self.madeAt = madeAt
        self.title = title
        self.showTitle = showTitle
        self.publishedAt = publishedAt
    }
}

/// An episode's bookmarks, from its start to its end; never empty. The rules
/// for their order and for the Markdown, and their cases, are shared with the
/// phone (fixtures/bookmarks).
public struct BookmarkedEpisode: Sendable, Equatable, Identifiable {
    public let episode: EpisodeRef
    public let bookmarks: [BookmarkSummary]

    public var id: EpisodeRef { episode }

    /// The episodes of `bookmarks` (in any order), the one bookmarked last first.
    public static func episodes(of bookmarks: [BookmarkSummary]) -> [BookmarkedEpisode] {
        Dictionary(grouping: bookmarks, by: \.episode)
            .map { episode, its in
                BookmarkedEpisode(
                    episode: episode,
                    bookmarks: its.sorted {
                        ($0.positionSec, $0.madeAt, ExactString($0.id)) < (
                            $1.positionSec, $1.madeAt, ExactString($1.id)
                        )
                    })
            }
            .map { (last: $0.bookmarks.map(\.madeAt).max() ?? 0, group: $0) }
            .sorted { lhs, rhs in
                if lhs.last != rhs.last { return lhs.last > rhs.last }
                let (left, right) = (lhs.group.episode, rhs.group.episode)
                return (ExactString(left.showID), ExactString(left.guid))
                    < (ExactString(right.showID), ExactString(right.guid))
            }
            .map(\.group)
    }

    /// `episodes` as a Markdown file, dates in the calendar's time zone.
    public static func markdown(_ episodes: [BookmarkedEpisode], calendar: Calendar) -> String {
        var out = "# Bookmarks\n"
        for episode in episodes {
            guard let details = episode.bookmarks.first else { continue }
            out += "\n## \(plain(details.title) ?? "Untitled episode")\n"
            let line = [plain(details.showTitle), details.publishedAt.map { day($0, calendar) }].compactMap(\.self)
            if !line.isEmpty { out += "\n\(line.joined(separator: " · "))\n" }
            out += "\n"
            for bookmark in episode.bookmarks { out += item(bookmark) + "\n" }
        }
        return out
    }

    /// "12:34", "1:02:03": a moment in an episode.
    public static func moment(_ seconds: Int64) -> String {
        let twoDigits = { (value: Int64) in value < 10 ? "0\(value)" : "\(value)" }
        let (hours, minutes, rest) = (seconds / 3600, seconds / 60 % 60, twoDigits(seconds % 60))
        return hours > 0 ? "\(hours):\(twoDigits(minutes)):\(rest)" : "\(minutes):\(rest)"
    }

    private static func item(_ bookmark: BookmarkSummary) -> String {
        let moment = "- **\(moment(bookmark.positionSec))**"
        guard let note = bookmark.note else { return moment }
        // By scalar: CR LF is one `Character`.
        var lines = [String.UnicodeScalarView()]
        var last: Unicode.Scalar?
        for scalar in note.unicodeScalars {
            switch scalar {
            case "\n" where last == "\r": break
            case "\n", "\r": lines.append(String.UnicodeScalarView())
            default: lines[lines.count - 1].append(scalar)
            }
            last = scalar
        }
        let indented = lines.enumerated().map { $0 == 0 || $1.isEmpty ? String($1) : "  " + String($1) }
        return moment + " " + indented.joined(separator: "\n")
    }

    /// A title as text: Markdown's own signs escaped. Nil when there is none.
    private static func plain(_ title: String?) -> String? {
        guard let title = title?.collapsingWhitespace, !title.isEmpty else { return nil }
        var out = String.UnicodeScalarView()
        for scalar in title.unicodeScalars {
            if #"\`*_[]<>#~"#.unicodeScalars.contains(scalar) { out.append("\\") }
            out.append(scalar)
        }
        return String(out)
    }

    /// "2026-12-04".
    private static func day(_ milliseconds: Int64, _ calendar: Calendar) -> String {
        let date = Instant(millisecondsSinceEpoch: milliseconds).date
        return date.formatted(
            Date.ISO8601FormatStyle(timeZone: calendar.timeZone).year().month().day().dateSeparator(.dash))
    }
}
