import Foundation
import SonicFeed
import SonicModel
import SonicSync
import SwiftData
import Synchronization

/// What a refresh needs to know about a followed show, without SwiftData types,
/// so it can cross from the store's actor to the network code.
struct ShowFetchState: Sendable {
    let showID: String
    let feedURL: String
    let etag: String?
    let lastModified: String?
}

/// The HTTP validators a fetch returned, kept for the next conditional request.
struct Validators: Sendable {
    let etag: String?
    let lastModified: String?
}

/// The library's writes, on a context of their own.
///
/// Every method is one unit of work: it reads, changes and saves, or rolls back
/// and throws. Nothing awaits inside a method, so no two of them interleave
/// (actor reentrancy only happens at an `await`). Network and parsing stay
/// outside, in `Library`: the actor only ever holds the database.
///
/// Screens read through the app's main context (`@Query`); SwiftData merges
/// what this context saves into it.
@ModelActor
actor LibraryStore {
    /// Rings after every save that touched something Drive carries, except sync's own.
    nonisolated let syncedChanges = ChangeBell()
    /// Ring after every save that touched what search keeps in memory: shows and
    /// episodes, and transcripts. Playback saves its place all the time, and rings neither.
    nonisolated let catalogueChanges = ChangeBell()
    nonisolated let transcriptChanges = ChangeBell()
    /// Rings after every save that can change when something was last heard (`LastHeard`): of
    /// the history, or of what is in a playlist. Nor does this one ring for a saved place.
    nonisolated let heardChanges = ChangeBell()
    /// Rings after every save that can change when a show was last updated (`lastUpdated`): of
    /// its episodes. A check that finds nothing new changes only the show, and does not ring. The
    /// first place saved in an episode does, since it is linked to it; the many after it do not.
    nonisolated let episodeChanges = ChangeBell()

    // MARK: - Reading

    func fetchState(of showID: String) throws -> ShowFetchState? {
        try show(showID).map {
            ShowFetchState(showID: $0.showID, feedURL: $0.feedURL, etag: $0.etag, lastModified: $0.lastModified)
        }
    }

    /// Every followed show's id, by when it was followed.
    func followedShowIDs() throws -> [String] {
        try modelContext.fetch(FetchDescriptor<Show>(sortBy: [SortDescriptor(\.subscribedAt)])).map(\.showID)
    }

    // MARK: - Following

    /// Adds a newly followed show and every episode in its feed. Returns false,
    /// changing nothing, when the show is already followed.
    func addShow(_ feed: Feed, feedURL: String, validators: Validators, now: Int64) throws -> Bool {
        let showID = feed.id.value
        if try show(showID) != nil { return false }
        try saving {
            let show = Show(showID: showID, feedURL: feedURL, subscribedAt: now, changedAt: now)
            show.apply(feed)
            show.etag = validators.etag
            show.lastModified = validators.lastModified
            show.lastRefreshAt = now
            modelContext.insert(show)
            // Following again outdates an earlier unfollow.
            try clearRemoval(.subscriptions, showID)
            _ = try storeEpisodes(of: show, from: feed, now: now)
            try storeTranscripts(of: showID, from: feed)
            try storeCredits(of: showID, from: feed)
        }
        return true
    }

    /// Unfollows a show: its episodes go, its progress stays (it is the owner's),
    /// and a removal marker tells other devices to unfollow it too.
    func unfollow(_ showID: String, now: Int64) throws {
        try saving {
            if let show = try show(showID) { modelContext.delete(show) }
            try removeTranscripts(of: showID)
            try removeCredits(of: showID)
            try markRemoved(.subscriptions, showID, now: now)
        }
    }

    // MARK: - Refreshing

    /// Stores what a refresh read. `movedTo` is the feed's new address when it
    /// moved (a permanent redirect or `itunes:new-feed-url`), which is a change of
    /// the subscription record; nothing else a refresh does is. Returns the keys
    /// of the episodes seen for the first time, newest first, or nil when the
    /// show was unfollowed while its feed was being fetched.
    func applyRefresh(
        of showID: String, feed: Feed, movedTo: String?, validators: Validators, now: Int64
    ) throws -> [String]? {
        guard let show = try show(showID) else { return nil }
        var added: [String] = []
        try saving {
            show.apply(feed)
            if let movedTo {
                show.feedURL = movedTo
                show.changedAt = now
            }
            show.etag = validators.etag
            show.lastModified = validators.lastModified
            show.lastRefreshAt = now
            show.assign(\.refreshError, nil)
            added = try storeEpisodes(of: show, from: feed, now: now)
            try storeTranscripts(of: showID, from: feed)
            try storeCredits(of: showID, from: feed)
        }
        return added
    }

    /// Records a check that found the feed unchanged (HTTP 304).
    func recordUnchanged(_ showID: String, now: Int64) throws {
        guard let show = try show(showID) else { return }
        try saving {
            show.lastRefreshAt = now
            show.assign(\.refreshError, nil)
        }
    }

    /// Records a failed check. The show and its episodes stay as they were.
    func recordFailure(_ showID: String, reason: String, now: Int64) throws {
        guard let show = try show(showID) else { return }
        try saving {
            show.lastRefreshAt = now
            show.assign(\.refreshError, reason)
        }
    }

    /// Forgets what the feeds are asked "modified since?" with, so the next check reads them whole.
    func forgetValidators() throws {
        try saving {
            for show in try modelContext.fetch(FetchDescriptor<Show>()) {
                show.assign(\.etag, nil)
                show.assign(\.lastModified, nil)
            }
        }
    }

    // MARK: - Progress

    /// Sets an episode's progress, creating the record when there is none and
    /// linking it to the episode's row when the show is followed. Saving the same
    /// state again writes nothing, so it produces no change for sync.
    func setProgress(
        showID: String, episodeGuid: String, positionSec: Int64, durationSec: Int64?, played: Bool, now: Int64
    ) throws {
        try saving {
            let record: ListeningProgress
            if let existing = try progress(showID, episodeGuid) {
                guard
                    existing.positionSec != positionSec || existing.durationSec != durationSec
                        || existing.played != played
                else { return }
                record = existing
                record.positionSec = positionSec
                record.played = played
            } else {
                record = ListeningProgress(
                    showID: showID, episodeGuid: episodeGuid, positionSec: positionSec, played: played,
                    changedAt: now)
                modelContext.insert(record)
            }
            record.durationSec = durationSec
            record.changedAt = now
            if record.episode == nil { record.episode = try episode(showID, episodeGuid) }
        }
    }

    // MARK: - Episodes

    /// Stores a feed's episodes: new ones get `now` as their first-seen time,
    /// known ones keep theirs, ones no longer in the feed stay but are marked.
    /// Progress waiting for an episode (synced, or kept from an earlier follow)
    /// is linked to it. Returns the new keys, newest first (undated ones last, in
    /// feed order).
    private func storeEpisodes(of show: Show, from feed: Feed, now: Int64) throws -> [String] {
        let showID = show.showID
        // Keys compare exactly (ExactString): Swift's `String ==` would treat two
        // differently written keys as one, where SQLite and the contract do not.
        var known: [ExactString: Episode] = [:]
        for episode in try modelContext.fetch(FetchDescriptor<Episode>(predicate: #Predicate { $0.showID == showID })) {
            known[ExactString(episode.guid)] = episode
        }

        var inFeed = Set<ExactString>()
        var added: [(order: Int, item: FeedItem)] = []
        for (order, item) in feed.items.enumerated() {
            let key = ExactString(item.key)
            inFeed.insert(key)
            if let episode = known[key] {
                episode.apply(item)
            } else {
                let episode = Episode(
                    showID: showID, guid: item.key, firstSeenAt: now,
                    publishedAt: item.publishedAt?.millisecondsSinceEpoch)
                episode.apply(item)
                modelContext.insert(episode)
                episode.show = show
                known[key] = episode
                added.append((order, item))
            }
        }
        for (key, episode) in known where !inFeed.contains(key) {
            episode.assign(\.inFeed, false)
        }

        let waiting = try modelContext.fetch(
            FetchDescriptor<ListeningProgress>(predicate: #Predicate { $0.showID == showID && $0.episode == nil }))
        for record in waiting {
            if let episode = known[ExactString(record.episodeGuid)] { record.episode = episode }
        }

        // Newest first; undated last; ties and undated ones keep feed order.
        return
            added
            .sorted { lhs, rhs in
                let left = lhs.item.publishedAt ?? .first.adding(milliseconds: -1)
                let right = rhs.item.publishedAt ?? .first.adding(milliseconds: -1)
                return left != right ? left > right : lhs.order < rhs.order
            }
            .map(\.item.key)
    }

    // MARK: - Lookups and saving

    func show(_ showID: String) throws -> Show? {
        var descriptor = FetchDescriptor<Show>(predicate: #Predicate { $0.showID == showID })
        descriptor.fetchLimit = 1
        return try modelContext.fetch(descriptor).first
    }

    func episode(_ showID: String, _ guid: String) throws -> Episode? {
        var descriptor = FetchDescriptor<Episode>(predicate: #Predicate { $0.showID == showID && $0.guid == guid })
        descriptor.fetchLimit = 1
        return try modelContext.fetch(descriptor).first
    }

    func progress(_ showID: String, _ guid: String) throws -> ListeningProgress? {
        var descriptor = FetchDescriptor<ListeningProgress>(
            predicate: #Predicate { $0.showID == showID && $0.episodeGuid == guid })
        descriptor.fetchLimit = 1
        return try modelContext.fetch(descriptor).first
    }

    func removal(_ kind: String, _ key1: String, _ key2: String = "") throws -> Removal? {
        var descriptor = FetchDescriptor<Removal>(
            predicate: #Predicate { $0.kind == kind && $0.key1 == key1 && $0.key2 == key2 })
        descriptor.fetchLimit = 1
        return try modelContext.fetch(descriptor).first
    }

    // MARK: - Removal markers

    /// Leaves a marker that tells other devices a record of `kind` was removed.
    /// Call it inside `saving`, with the removal itself.
    func markRemoved(_ kind: Kind, _ key1: String, _ key2: String = "", now: Int64) throws {
        if let marker = try removal(kind.rawValue, key1, key2) {
            marker.removedAt = now
        } else {
            modelContext.insert(Removal(kind: kind.rawValue, key1: key1, key2: key2, removedAt: now))
        }
    }

    /// Drops the marker of a record that is back: a record and its marker never
    /// exist together (schema/README.md). Call it inside `saving`.
    func clearRemoval(_ kind: Kind, _ key1: String, _ key2: String = "") throws {
        if let marker = try removal(kind.rawValue, key1, key2) { modelContext.delete(marker) }
    }

    /// Runs `change` and saves it as one unit, or rolls everything back and
    /// rethrows. `fromSync`: the change came from Drive, so it is none to send there.
    func saving(fromSync: Bool = false, _ change: () throws -> Void) throws {
        do {
            try change()
            guard modelContext.hasChanges else { return }
            let isSynced = !fromSync && hasChanges(where: Self.isSynced)
            let isCatalogue = hasChanges { $0 is Show || $0 is Episode }
            let isEpisode = hasChanges { $0 is Episode }
            let isTranscript = hasChanges { $0 is EpisodeTranscript }
            let isHeard = hasChanges { $0 is HistoryEntry || $0 is PlaylistItem }
            try modelContext.save()
            if isSynced { syncedChanges.ring() }
            if isCatalogue { catalogueChanges.ring() }
            if isEpisode { episodeChanges.ring() }
            if isTranscript { transcriptChanges.ring() }
            if isHeard { heardChanges.ring() }
        } catch {
            modelContext.rollback()
            SonicLog.db.error("could not save the library: \(String(describing: error), privacy: .public)")
            throw error
        }
    }

    /// Whether a row is of a kind Drive carries. Not every such row is a change for
    /// Drive (a refresh's bookkeeping is on `Show`); sync compares fingerprints to tell.
    private static func isSynced(_ model: any PersistentModel) -> Bool {
        switch model {
        case is Show, is ListeningProgress, is Removal, is HistoryEntry, is SavedEpisode, is Playlist,
            is PlaylistItem, is Bookmark, is DigestRecord:
            true
        default: false
        }
    }

    /// Whether what is about to be saved includes such a row.
    private func hasChanges(where isOne: (any PersistentModel) -> Bool) -> Bool {
        modelContext.changedModelsArray.contains(where: isOne)
            || modelContext.insertedModelsArray.contains(where: isOne)
            || modelContext.deletedModelsArray.contains(where: isOne)
    }
}

/// Tells one listener that something happened, from any thread, and counts how often.
final class ChangeBell: Sendable {
    private let state = Mutex<(count: Int, listener: (@Sendable () -> Void)?)>((0, nil))

    /// How many times it has rung.
    var count: Int { state.withLock { $0.count } }

    func listen(_ listener: @escaping @Sendable () -> Void) {
        state.withLock { $0.listener = listener }
    }

    func ring() {
        state.withLock { state in
            state.count += 1
            return state.listener
        }?()
    }
}

// MARK: - Copying feed details onto records

/// Assigns only values that differ. Setting a SwiftData property marks its row
/// changed even when the value is the same, and every changed row is written
/// and announced to observers on save; a refresh of an unchanged feed should
/// write nothing.
protocol AssignsChanges: AnyObject {}

extension AssignsChanges {
    func assign<Value: Equatable>(_ keyPath: ReferenceWritableKeyPath<Self, Value>, _ value: Value) {
        if self[keyPath: keyPath] != value { self[keyPath: keyPath] = value }
    }

    // Text is compared byte for byte, as the Drive contract does: with Swift's
    // `!=`, a composed "é" would never replace a decomposed one.

    func assign(_ keyPath: ReferenceWritableKeyPath<Self, String>, _ value: String) {
        if !self[keyPath: keyPath].exactlyEquals(value) { self[keyPath: keyPath] = value }
    }

    func assign(_ keyPath: ReferenceWritableKeyPath<Self, String?>, _ value: String?) {
        if self[keyPath: keyPath].map(ExactString.init) != value.map(ExactString.init) {
            self[keyPath: keyPath] = value
        }
    }
}

extension ListeningProgress: AssignsChanges {}
extension Removal: AssignsChanges {}

extension Show: AssignsChanges {
    /// The show's details from its feed. Synced fields are the caller's to set.
    func apply(_ feed: Feed) {
        assign(\.title, feed.title)
        assign(\.author, feed.author)
        assign(\.summary, feed.description)
        assign(\.imageURL, feed.imageURL)
        assign(\.link, feed.link)
        assign(\.language, feed.language)
        assign(\.explicit, feed.explicit)
        assign(\.showType, feed.type)
    }
}

extension Episode: AssignsChanges {
    /// The episode's details from its feed item; it is in the feed again.
    func apply(_ item: FeedItem) {
        let published = item.publishedAt?.millisecondsSinceEpoch
        assign(\.title, item.title)
        assign(\.publishedAt, published)
        assign(\.listedAt, published ?? firstSeenAt)
        assign(\.enclosureURL, item.enclosure?.url)
        assign(\.enclosureType, item.enclosure?.type)
        assign(\.enclosureLength, item.enclosure?.length)
        assign(\.durationSec, item.durationSec)
        assign(\.seasonNumber, item.season)
        assign(\.episodeNumber, item.episode)
        assign(\.episodeType, item.episodeType)
        assign(\.explicit, item.explicit)
        assign(\.link, item.link)
        assign(\.imageURL, item.imageURL)
        assign(\.showNotes, item.description)
        assign(\.chaptersURL, item.chaptersURL)
        assign(\.inFeed, true)
    }
}
