import Foundation
import SonicModel
import SwiftData

/// An episode's details as a saved entry, a playlist item or a bookmark carries them (the
/// contract's `episodeCache`): what lists and the player use for an episode the
/// library does not have, because its show is not followed.
public struct EpisodeCache: Sendable, Equatable {
    public var title: String?
    public var showTitle: String?
    /// The show's feed: how it could be followed.
    public var feedURL: String?
    public var enclosureURL: String?
    public var publishedAt: Int64?
    public var durationSec: Int64?

    public init(
        title: String? = nil, showTitle: String? = nil, feedURL: String? = nil, enclosureURL: String? = nil,
        publishedAt: Int64? = nil, durationSec: Int64? = nil
    ) {
        self.title = title
        self.showTitle = showTitle
        self.feedURL = feedURL
        self.enclosureURL = enclosureURL
        self.publishedAt = publishedAt
        self.durationSec = durationSec
    }

    /// The copy to use of several of one episode: the first that knows the
    /// audio address, since only that one can play; else the first.
    public static func best(of caches: [EpisodeCache]) -> EpisodeCache? {
        caches.first { $0.enclosureURL != nil } ?? caches.first
    }
}

/// A row that carries an episode's cached details.
public protocol CachesEpisode: AnyObject {
    var showID: String { get }
    var episodeGuid: String { get }
    var title: String? { get set }
    var showTitle: String? { get set }
    var feedURL: String? { get set }
    var enclosureURL: String? { get set }
    var publishedAt: Int64? { get set }
    var durationSec: Int64? { get set }
}

extension CachesEpisode {
    /// The episode's key.
    public var ref: EpisodeRef { EpisodeRef(showID: showID, guid: episodeGuid) }

    /// The details, as a value.
    public var cache: EpisodeCache {
        EpisodeCache(
            title: title, showTitle: showTitle, feedURL: feedURL, enclosureURL: enclosureURL,
            publishedAt: publishedAt, durationSec: durationSec)
    }

    func apply(_ cache: EpisodeCache) {
        title = cache.title
        showTitle = cache.showTitle
        feedURL = cache.feedURL
        enclosureURL = cache.enclosureURL
        publishedAt = cache.publishedAt
        durationSec = cache.durationSec
    }
}

extension SavedEpisode: CachesEpisode, AssignsChanges {}
extension PlaylistItem: CachesEpisode {}

// MARK: - The store's side

extension LibraryStore {
    /// The details some playlist, saved entry or bookmark keeps of an episode,
    /// if any does. Playlists are asked first and bookmarks last, as on the phone.
    func cachedDetails(of ref: EpisodeRef) throws -> EpisodeCache? {
        let items = try modelContext.fetch(PlaylistItem.ofEpisode(ref)).map(\.cache)
        let saved = try modelContext.fetch(SavedEpisode.withKey(ref)).map(\.cache)
        let bookmarks = try modelContext.fetch(Bookmark.withGuids([ref.guid])).filter { $0.ref == ref }.map(\.cache)
        return EpisodeCache.best(of: items + saved + bookmarks)
    }

    /// The details to keep with a new saved entry or playlist item, so another
    /// device can show the episode before it has the feed. The library's copy
    /// comes first; what it lacks comes from an earlier cache.
    func detailsToCache(of ref: EpisodeRef) throws -> EpisodeCache {
        let episode = try episode(ref.showID, ref.guid)
        let show = try show(ref.showID)
        let cached = episode == nil || show == nil ? try cachedDetails(of: ref) : nil
        return EpisodeCache(
            title: episode?.title ?? cached?.title,
            showTitle: show?.title ?? cached?.showTitle,
            feedURL: show?.feedURL ?? cached?.feedURL,
            enclosureURL: episode?.enclosureURL ?? cached?.enclosureURL,
            publishedAt: episode?.publishedAt ?? cached?.publishedAt,
            durationSec: episode?.durationSec ?? cached?.durationSec)
    }
}
