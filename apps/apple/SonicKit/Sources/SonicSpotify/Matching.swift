import Foundation
import SonicDirectory
import SonicModel

/// A show in the owner's Spotify library. Spotify shares no feed for it.
public struct SpotifyShow: Sendable, Hashable, Identifiable {
    public let id: String
    public let name: String
    /// Deprecated in Spotify's API, so it may be missing.
    public let publisher: String?
    /// Its page on Spotify.
    public let url: String?

    public init(id: String, name: String, publisher: String? = nil, url: String? = nil) {
        self.id = id
        self.name = name
        self.publisher = publisher
        self.url = url
    }
}

/// An episode saved in the owner's Spotify library.
public struct SpotifyEpisode: Sendable, Hashable, Identifiable {
    public let id: String
    public let name: String
    /// The start of its release day in UTC; nil when Spotify gives only a month or a year.
    public let releaseDate: Instant?
    /// Its show, which need not be followed.
    public let show: SpotifyShow
    /// Its page on Spotify.
    public let url: String?

    public init(id: String, name: String, releaseDate: Instant?, show: SpotifyShow, url: String? = nil) {
        self.id = id
        self.name = name
        self.releaseDate = releaseDate
        self.show = show
        self.url = url
    }
}

/// A directory result for a Spotify show, and how well it fits.
public struct ShowCandidate: Sendable, Hashable, Identifiable {
    public let result: DirectoryShow
    /// Title similarity, plus up to 0.1 for the publisher.
    public let score: Double
    /// How alike the two titles are, from 0 to 1.
    public let titleSimilarity: Double
    /// How alike the publishers are; nil when either is not known.
    let publisherSimilarity: Double?

    /// Whether both publishers are known and are not one written two ways.
    var isByAnother: Bool { publisherSimilarity.map { $0 < Matching.publisherThreshold } ?? false }

    public var id: Int64 { result.id }
}

/// Finds Spotify's shows among directory results, and its saved episodes in
/// feeds, by the rules of `fixtures/spotify-import/README.md`. A port of
/// `matching.py` in tools/. A wrong match is worse than none, so the thresholds
/// are strict and the owner sees what they leave out.
enum Matching {
    /// Below this title similarity a show is not taken without asking.
    static let showThreshold = 0.85
    /// Publishers at least this similar are taken for the same one.
    static let publisherThreshold = 0.5
    /// Episode titles must be at least this similar.
    static let episodeThreshold = 0.9
    /// How far a feed's date may be from Spotify's release day, in days.
    static let exactTitleDays: Int64 = 7
    static let nearTitleDays: Int64 = 2

    // MARK: - Shows

    /// Every directory result for a show, best first, weak ones included: the
    /// owner may know better. Equal scores keep the directory's order.
    static func rank(_ results: [DirectoryShow], for show: SpotifyShow) -> [ShowCandidate] {
        let name = FoldedTitle(show.name)
        let publisher = show.publisher.map(FoldedTitle.init)
        let candidates = results.map { result in
            let title = name.similarity(to: FoldedTitle(result.title ?? ""))
            var byPublisher: Double?
            if let publisher, let author = result.author.map(FoldedTitle.init), !publisher.scalars.isEmpty,
                !author.scalars.isEmpty
            {
                byPublisher = publisher.similarity(to: author)
            }
            return ShowCandidate(
                result: result, score: rounded(title + 0.1 * (byPublisher ?? 0)), titleSimilarity: title,
                publisherSimilarity: byPublisher)
        }
        // By offset too, since `sorted` does not promise to keep the order of equals.
        return candidates.enumerated()
            .sorted { ($1.element.score, $0.offset) < ($0.element.score, $1.offset) }
            .map(\.element)
    }

    /// The best result close enough to take without asking: one with the show's
    /// title, or with one close to it unless it is by another publisher. A few
    /// letters may be all that parts two shows.
    static func taken(from ranked: [ShowCandidate]) -> ShowCandidate? {
        ranked.first { $0.titleSimilarity == 1 || ($0.titleSimilarity >= showThreshold && !$0.isByAnother) }
    }

    /// Three decimals of the double's exact value, halves to even, which is what
    /// C's formatting does (and Python's `round`).
    private static func rounded(_ score: Double) -> Double {
        Double(String(format: "%.3f", score)) ?? score
    }

    // MARK: - Episodes

    /// A feed's items as matching needs them, worked out once for all of a
    /// show's saved episodes (some feeds hold thousands).
    struct FeedTitles: Sendable {
        fileprivate struct Item {
            let title: FoldedTitle
            /// Days since 1970 in UTC.
            let day: Int64?
        }

        fileprivate let items: [Item]

        init(_ items: some Sequence<(title: String?, publishedAt: Instant?)>) {
            self.items = items.map { Item(title: FoldedTitle($0.title ?? ""), day: $0.publishedAt.map(Matching.day)) }
        }
    }

    /// The index of the feed item a saved episode is, by title and date.
    static func item(for episode: SpotifyEpisode, in feed: FeedTitles) -> Int? {
        let title = FoldedTitle(episode.name)
        guard !title.scalars.isEmpty else { return nil }
        guard let released = episode.releaseDate.map(day) else {
            // Without a day to tell them apart, an exact title must be unique.
            let exact = feed.items.indices.filter { feed.items[$0].title == title }
            return exact.count == 1 ? exact[0] : nil
        }
        var best: (index: Int, rank: (Int, Int64, Double))?
        for (index, item) in feed.items.enumerated() {
            guard let rank = rank(item, title: title, released: released) else { continue }
            // Only a better one replaces it: equals keep the feed's order.
            if best == nil || rank < best!.rank { best = (index, rank) }
        }
        return best?.index
    }

    // MARK: - From a feed to Spotify

    /// Whether a show on Spotify is the one a feed calls `title`.
    static func isShow(_ show: SpotifyShow, named title: String) -> Bool {
        FoldedTitle(show.name).similarity(to: FoldedTitle(title)) >= showThreshold
    }

    /// Those of Spotify's episodes that are the one a feed calls `title`, the likeliest first:
    /// by the rules of `item(for:in:)`, the other way round. One without a release day is none
    /// of them, and without the feed's date there must be only one.
    static func ranked(_ listed: [ListedEpisode], title: String, publishedAt: Instant?) -> [ListedEpisode] {
        let wanted = FeedTitles.Item(title: FoldedTitle(title), day: publishedAt.map(day))
        guard !wanted.title.scalars.isEmpty else { return [] }
        let matches = listed.enumerated().compactMap { offset, episode in
            episode.releaseDate.map(day)
                .flatMap { rank(wanted, title: FoldedTitle(episode.name), released: $0) }
                .map { (rank: $0, offset: offset, episode: episode) }
        }
        if wanted.day == nil && matches.count > 1 { return [] }
        // By offset too, since `sorted` does not promise to keep the order of equals.
        return matches.sorted { $0.rank == $1.rank ? $0.offset < $1.offset : $0.rank < $1.rank }.map(\.episode)
    }

    /// How an item ranks as `title`, released on day `released`; less is better,
    /// nil is not a match. An exact title comes before a near one whatever their
    /// dates, since a daily show's titles may differ by a digit.
    private static func rank(_ item: FeedTitles.Item, title: FoldedTitle, released: Int64) -> (Int, Int64, Double)? {
        let apart = item.day.map { abs($0 - released) }
        if item.title == title {
            // Without a date it ranks as the furthest acceptable one.
            let days = apart ?? exactTitleDays
            return days <= exactTitleDays ? (0, days, -1) : nil
        }
        // The date first: it is cheap, and leaves few titles to compare.
        guard let apart, apart <= nearTitleDays, title.hasSameNumbers(as: item.title) else { return nil }
        let similarity = title.similarity(to: item.title)
        return similarity >= episodeThreshold ? (1, apart, -similarity) : nil
    }

    /// The day an instant falls on in UTC, counted from 1970.
    private static func day(_ instant: Instant) -> Int64 {
        Int64((Double(instant.millisecondsSinceEpoch) / 86_400_000).rounded(.down))
    }
}
