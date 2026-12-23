import SonicModel

/// An episode as lists show it, whether or not the library has it.
///
/// Home and a show's page list the library's own episodes. Up Next, Downloads,
/// Saved and playlists name episodes by key, and may name one whose show is not
/// followed (from an imported playlist, or saved before unfollowing): that one
/// is shown from the details cached with it.
public struct EpisodeSummary: Sendable, Equatable {
    public let ref: EpisodeRef
    public let title: String?
    public let showTitle: String?
    public let artworkURL: String?
    public let publishedAt: Int64?
    public let durationSec: Int64?
    public let state: EpisodeState
    /// Whether an audio address is known, so the episode can stream or download.
    public let hasAudio: Bool
    /// The show's feed, when it is known: how the show could be followed.
    public let feedURL: String?
    /// Whether the episode's show is followed.
    public let isFollowed: Bool
    /// The episode's own page, and its show's website: what a shared link leads to.
    private let page: String?
    private let showPage: String?

    /// What is handed to another app to share the episode, at `positionSec` when given.
    public func shared(at positionSec: Int64? = nil) -> SharedEpisode? {
        SharedEpisode(title: title, show: showTitle, page: page, showPage: showPage, positionSec: positionSec)
    }

    /// An episode of the library.
    public init(_ episode: Episode) {
        self.init(
            ref: EpisodeRef(showID: episode.showID, guid: episode.guid), episode: episode, show: episode.show,
            progress: episode.progress, cached: nil)!
    }

    /// An episode known by its key, from what the library and the caches have of
    /// it: the library's copy wins, field by field. Nil when nothing knows it.
    public init?(
        ref: EpisodeRef, episode: Episode?, show: Show?, progress: ListeningProgress?, cached: EpisodeCache?
    ) {
        guard episode != nil || cached != nil else { return nil }
        let duration = episode?.durationSec ?? cached?.durationSec
        self.ref = ref
        title = episode?.title ?? cached?.title
        showTitle = show?.title ?? cached?.showTitle
        artworkURL = episode?.imageURL ?? show?.imageURL
        publishedAt = episode?.publishedAt ?? cached?.publishedAt
        durationSec = duration
        state = EpisodeState(
            positionSec: progress?.positionSec, durationSec: progress?.durationSec ?? duration,
            played: progress?.played)
        hasAudio = episode?.enclosureURL != nil || cached?.enclosureURL != nil
        feedURL = show?.feedURL ?? cached?.feedURL
        isFollowed = show != nil
        page = episode?.link
        showPage = show?.link
    }
}

/// What the library and the caches have of the episodes in a list, filed by
/// key, so each row is found without a query of its own.
public struct EpisodeIndex {
    private var episodes: [EpisodeRef: Episode] = [:]
    private var progress: [EpisodeRef: ListeningProgress] = [:]
    private var caches: [EpisodeRef: [EpisodeCache]] = [:]
    private var shows: [ExactString: Show] = [:]
    private var saved: Set<EpisodeRef> = []

    public init(
        episodes: [Episode], shows: [Show], progress: [ListeningProgress], items: [PlaylistItem],
        saved: [SavedEpisode], bookmarks: [Bookmark] = []
    ) {
        for episode in episodes { self.episodes[EpisodeRef(showID: episode.showID, guid: episode.guid)] = episode }
        for show in shows { self.shows[ExactString(show.showID)] = show }
        for record in progress {
            self.progress[EpisodeRef(showID: record.showID, guid: record.episodeGuid)] = record
        }
        // Playlists first, as the player looks (`LibraryStore.cachedDetails`).
        for item in items { caches[item.ref, default: []].append(item.cache) }
        for entry in saved {
            caches[entry.ref, default: []].append(entry.cache)
            self.saved.insert(entry.ref)
        }
        for bookmark in bookmarks { caches[bookmark.ref, default: []].append(bookmark.cache) }
    }

    /// The library's episode; nil when its show is not followed, or when the
    /// episode left the feed before the show was.
    public func episode(_ ref: EpisodeRef) -> Episode? { episodes[ref] }

    public func isSaved(_ ref: EpisodeRef) -> Bool { saved.contains(ref) }

    /// What to show of an episode; nil when nothing knows it any more.
    public func summary(_ ref: EpisodeRef) -> EpisodeSummary? {
        EpisodeSummary(
            ref: ref, episode: episodes[ref], show: shows[ExactString(ref.showID)], progress: progress[ref],
            cached: caches[ref].flatMap(EpisodeCache.best))
    }
}
