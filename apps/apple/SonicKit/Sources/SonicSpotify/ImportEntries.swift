import Observation
import SonicDirectory
import SonicLibrary
import SonicModel

/// The feed a Spotify show will be followed by, and how it was chosen.
public struct ChosenFeed: Sendable, Equatable {
    public enum Source: Sendable {
        /// The best directory result, close enough to take without asking.
        case directory
        /// A directory result the owner picked.
        case picked
        /// An address the owner pasted.
        case pasted
    }

    public let url: String
    public let title: String?
    public let author: String?
    public let artworkURL: String?
    public let source: Source
    /// Whether the feed's title is the Spotify show's, but for case, accents and punctuation.
    public let hasSameTitle: Bool
    /// Whether it is by someone else than the show on Spotify, as far as the names tell.
    public let isByAnother: Bool

    init(_ candidate: ShowCandidate, source: Source) {
        url = candidate.result.feedURL
        title = candidate.result.title
        author = candidate.result.author
        artworkURL = candidate.result.artworkURL
        self.source = source
        hasSameTitle = candidate.titleSimilarity == 1
        isByAnother = candidate.isByAnother
    }

    init(pasted preview: FeedPreview) {
        url = preview.feedURL
        title = preview.title
        author = preview.author
        artworkURL = preview.imageURL
        source = .pasted
        // The owner's word is as good.
        hasSameTitle = true
        isByAnother = false
    }
}

/// One show in the review: followed on Spotify, or only the source of saved episodes.
@MainActor
@Observable
public final class ImportShow: Identifiable {
    /// Where looking for the show in the directory stands.
    public enum Search: Equatable {
        case waiting
        case searching
        case done
        /// Why it did not work, written to be shown.
        case failed(String)
    }

    /// What the show will be followed by.
    public enum Choice: Equatable {
        /// Not looked for yet.
        case undecided
        case feed(ChosenFeed)
        /// The directory has nothing close enough.
        case noneFound
        /// The owner said there is none.
        case noneWanted
    }

    public nonisolated let show: SpotifyShow
    /// Followed on Spotify, so it will be followed in Sonic (when included).
    public nonisolated let isFollowed: Bool
    public nonisolated var id: String { show.id }

    public internal(set) var search = Search.waiting
    /// Directory results, best first, weak ones too.
    public internal(set) var candidates: [ShowCandidate] = []
    public internal(set) var choice = Choice.undecided
    /// Its saved episodes, most recently saved first.
    public internal(set) var episodes: [ImportEpisode] = []
    /// Whether to follow it. Only for shows followed on Spotify.
    public var isIncluded = true

    /// Bumped by every search and every choice, so a late answer can tell it is stale.
    @ObservationIgnored var searches = 0
    @ObservationIgnored var choices = 0

    init(_ show: SpotifyShow, isFollowed: Bool) {
        self.show = show
        self.isFollowed = isFollowed
    }

    public var feed: ChosenFeed? {
        if case .feed(let feed) = choice { feed } else { nil }
    }

    /// Whether its feed, and its episodes' places in it, are known as well as they will be.
    public var isSettled: Bool {
        switch search {
        case .waiting, .searching: false
        case .done, .failed: !episodes.contains { $0.status == .waiting }
        }
    }

    /// Worth the owner's eye: no feed was found, or one of another name or by
    /// another publisher was taken.
    public var needsLook: Bool {
        switch choice {
        case .undecided, .noneWanted: false
        case .noneFound: true
        case .feed(let feed): feed.source == .directory && (!feed.hasSameTitle || feed.isByAnother)
        }
    }

    /// Whether the import will follow it.
    public var willBeFollowed: Bool { isFollowed && isIncluded && feed != nil }
}

/// One episode saved on Spotify, and its place in its show's feed.
@MainActor
@Observable
public final class ImportEpisode: Identifiable {
    public enum Status: Equatable {
        /// Its show's feed is not known or not read yet.
        case waiting
        case matched(Match)
        case unmatched(Reason)
    }

    /// The feed's episode that a saved one is.
    public struct Match: Sendable, Equatable {
        public let ref: EpisodeRef
        public let details: EpisodeCache
        /// Whether the feed's title is Spotify's, but for case, accents and punctuation.
        public let hasSameTitle: Bool
    }

    /// Why a saved episode cannot go into the playlist.
    public enum Reason: Sendable, Equatable {
        /// No public feed was found for its show, or the owner said there is none.
        case noFeed
        /// The feed could not be read; the reason is written to be shown.
        case feedUnreadable(String)
        case notInFeed
    }

    public nonisolated let episode: SpotifyEpisode
    public nonisolated var id: String { episode.id }
    public internal(set) var status = Status.waiting
    /// Whether it goes into the playlist (when matched).
    public var isIncluded = true

    init(_ episode: SpotifyEpisode) {
        self.episode = episode
    }

    public var match: Match? {
        if case .matched(let match) = status { match } else { nil }
    }

    /// Whether the import will put it in the playlist.
    public var willBeAdded: Bool { isIncluded && match != nil }
}
