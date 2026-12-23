/// What a filter asks about an episode.
public struct EpisodeFacts: Sendable, Equatable {
    public var positionSec: Int64?
    public var durationSec: Int64?
    public var played: Bool?
    public var isDownloaded: Bool
    public var isSaved: Bool

    public init(
        positionSec: Int64? = nil, durationSec: Int64? = nil, played: Bool? = nil, isDownloaded: Bool = false,
        isSaved: Bool = false
    ) {
        self.positionSec = positionSec
        self.durationSec = durationSec
        self.played = played
        self.isDownloaded = isDownloaded
        self.isSaved = isSaved
    }
}

/// What a list of episodes is narrowed to: an episode has to pass every part that is set.
public struct EpisodeFilter: Sendable, Hashable {
    public enum Listened: String, Sendable, CaseIterable { case unplayed, inProgress, played }

    /// Under half an hour, up to an hour, and longer.
    public enum Length: String, Sendable, CaseIterable { case short, medium, long }

    public var listened: Listened?
    public var downloaded: Bool
    public var saved: Bool
    public var length: Length?

    public init(listened: Listened? = nil, downloaded: Bool = false, saved: Bool = false, length: Length? = nil) {
        self.listened = listened
        self.downloaded = downloaded
        self.saved = saved
        self.length = length
    }

    /// Nothing is set: every episode passes.
    public var isEmpty: Bool { self == EpisodeFilter() }

    public func allows(_ facts: EpisodeFacts) -> Bool {
        (listened == nil || listened == Self.listened(facts))
            && (!downloaded || facts.isDownloaded)
            && (!saved || facts.isSaved)
            && (length == nil || length == Self.length(facts.durationSec))
    }

    private static func listened(_ facts: EpisodeFacts) -> Listened {
        if facts.played == true { return .played }
        return (facts.positionSec ?? 0) > 0 ? .inProgress : .unplayed
    }

    /// Nil when the length is not known, which a feed also says with a zero.
    private static func length(_ durationSec: Int64?) -> Length? {
        guard let durationSec, durationSec > 0 else { return nil }
        if durationSec < 30 * 60 { return .short }
        return durationSec <= 60 * 60 ? .medium : .long
    }
}

/// An episode as search looks at it.
public struct SearchableEpisode: Sendable {
    public let ref: EpisodeRef
    public let title: SearchText
    public let show: SearchText
    /// When it was published, or first seen.
    public let listedAt: Int64
    public var facts: EpisodeFacts

    public init(
        ref: EpisodeRef, title: SearchText, show: SearchText, listedAt: Int64, facts: EpisodeFacts = EpisodeFacts()
    ) {
        self.ref = ref
        self.title = title
        self.show = show
        self.listedAt = listedAt
        self.facts = facts
    }
}

/// Finds episodes among those of every show. The rule and its cases are shared
/// with the phone (fixtures/episode-search).
public enum EpisodeSearch {
    /// The episodes that `terms` find and `filter` lets through, the best match first.
    public static func find(
        _ terms: SearchTerms, in episodes: [SearchableEpisode], filter: EpisodeFilter = EpisodeFilter()
    ) -> [SearchableEpisode] {
        var byTitle: [SearchableEpisode] = []
        var withShow: [SearchableEpisode] = []
        for episode in episodes where filter.allows(episode.facts) {
            if terms.matches([episode.title]) {
                byTitle.append(episode)
            } else if terms.touches(episode.title), terms.matches([episode.title, episode.show]) {
                // A show's name alone finds the show, not everything it ever published.
                withShow.append(episode)
            }
        }
        return byTitle.sorted(by: isBefore) + withShow.sorted(by: isBefore)
    }

    private static func isBefore(_ lhs: SearchableEpisode, _ rhs: SearchableEpisode) -> Bool {
        isBefore((lhs.listedAt, lhs.ref), (rhs.listedAt, rhs.ref))
    }

    package typealias Place = (listedAt: Int64, ref: EpisodeRef)

    /// The newest first; for equal times by show id, then by key.
    package static func isBefore(_ lhs: Place, _ rhs: Place) -> Bool {
        if lhs.listedAt != rhs.listedAt { return lhs.listedAt > rhs.listedAt }
        let byShow = lhs.ref.showID.codePointCompare(rhs.ref.showID)
        return byShow != 0 ? byShow < 0 : lhs.ref.guid.codePointCompare(rhs.ref.guid) < 0
    }
}

/// Finds moments: bookmarks by their notes, transcripts by what is said in them.
/// Shared with the phone as well.
public enum MomentSearch {
    /// What a bookmark's note is searched as.
    public struct Note: Sendable, Equatable {
        public let id: String
        public let text: String?
        public let madeAt: Int64

        public init(id: String, text: String?, madeAt: Int64) {
            self.id = id
            self.text = text
            self.madeAt = madeAt
        }
    }

    /// Where a transcript has every word.
    public struct Hit: Sendable, Equatable {
        /// The first paragraph that has them.
        public let paragraph: Int
        /// How many have.
        public let count: Int

        public init(paragraph: Int, count: Int) {
            self.paragraph = paragraph
            self.count = count
        }
    }

    /// Whether `terms` are enough to look for: a single letter is in every paragraph.
    public static func isWorthwhile(_ terms: SearchTerms) -> Bool { terms.length >= 2 }

    /// The bookmarks whose notes have every word, the one made last first.
    public static func notes(_ terms: SearchTerms, in notes: [Note]) -> [Note] {
        guard isWorthwhile(terms) else { return [] }
        return notes.filter { terms.matches($0.text) }
            .sorted { $0.madeAt != $1.madeAt ? $0.madeAt > $1.madeAt : $0.id.codePointCompare($1.id) < 0 }
    }

    /// Where the words are in a transcript of `paragraphs` (text and speaker), or
    /// nil when none has them all.
    public static func transcript(_ terms: SearchTerms, in paragraphs: [SearchText]) -> Hit? {
        guard isWorthwhile(terms) else { return nil }
        let found = paragraphs.indices.filter { terms.matches([paragraphs[$0]]) }
        return found.first.map { Hit(paragraph: $0, count: found.count) }
    }

    private static let wordsBefore = 6

    /// `text` from shortly before the first of the words in it, so that what was
    /// found is in sight.
    public static func excerpt(_ terms: SearchTerms, of text: String) -> String {
        let words = text.collapsingWhitespace.unicodeScalars.split(separator: " ").map { String($0) }
        guard let first = words.firstIndex(where: { terms.touches(SearchText($0)) }), first > wordsBefore
        else { return text }
        return "… " + words[(first - wordsBefore)...].joined(separator: " ")
    }
}

/// The searches made last. The rule and its cases are shared with the phone
/// (fixtures/episode-search).
public enum RecentSearches {
    public static let kept = 10

    /// `recent`, latest first, once `searched` has been searched for.
    public static func adding(_ searched: String, to recent: [String]) -> [String] {
        let reading = SearchTerms.reading(searched)
        guard !reading.isEmpty else { return recent }
        let others = recent.filter { !SearchTerms.reading($0).utf8.elementsEqual(reading.utf8) }
        return Array(([searched.trimmingWhitespace] + others).prefix(kept))
    }
}
