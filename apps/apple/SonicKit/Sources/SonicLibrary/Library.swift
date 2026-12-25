import Foundation
import SonicFeed
import SonicModel
import SwiftData
import Synchronization

/// The time source for change times, so tests control them. The app's is
/// `CorrectedClock`, which follows Google's time when this Mac's runs behind.
public protocol ChangeClock: Sendable {
    func now() -> Instant
}

/// The Mac's own clock.
public struct SystemClock: ChangeClock {
    public init() {}

    public func now() -> Instant { .now() }
}

/// What following a show came to.
public enum FollowResult: Sendable, Equatable {
    case followed(showID: String, title: String?)
    case alreadyFollowed(showID: String)
    /// Why not, written to be shown.
    case failed(String)
}

/// What checking one show's feed found.
public struct RefreshResult: Sendable, Equatable {
    public let showID: String
    /// Episodes seen for the first time, newest first.
    public let newGuids: [String]
    /// Nil when the check worked; otherwise why not. A failure never removes anything.
    public let error: String?

    public init(showID: String, newGuids: [String] = [], error: String? = nil) {
        self.showID = showID
        self.newGuids = newGuids
        self.error = error
    }
}

/// What importing an OPML list came to.
public struct ImportResult: Sendable, Equatable {
    public struct Failure: Sendable, Equatable {
        /// The outline's title, or its feed address when it has none.
        public let name: String
        public let reason: String

        public init(name: String, reason: String) {
            self.name = name
            self.reason = reason
        }
    }

    public let followed: Int
    public let alreadyFollowed: Int
    public let failed: [Failure]

    public init(followed: Int, alreadyFollowed: Int, failed: [Failure]) {
        self.followed = followed
        self.alreadyFollowed = alreadyFollowed
        self.failed = failed
    }
}

/// The library: followed shows and their episodes, and what playback keeps
/// about them (progress, history, Up Next; `Listening.swift`).
///
/// It fetches and reads feeds itself, concurrently, and hands what it read to
/// `LibraryStore`, the actor that owns the database writes. Screens never call
/// the store; they read the same container through `@Query` and see every save.
///
/// Change times follow the phone's rules (ARCHITECTURE.md, "Rules worth knowing
/// before changing `:core:data`"): following, unfollowing and a feed moving
/// stamp the show's `changedAt`; a refresh that only updates caches does not.
public final class Library: Sendable {
    let store: LibraryStore
    let transport: any FeedTransport
    let clock: any ChangeClock
    /// Where downloaded episodes are; nil when this library keeps none (tests).
    public let downloadFolder: DownloadFolder?
    /// Finds the way over https to audio at a plain address.
    let audioRoute: AudioRoute
    /// Finds things in the library by words.
    public let search: LibrarySearch
    /// Fetches a transcript that another device made (`SyncCoordinator.madeTranscript`).
    let madeTranscripts = Mutex<(@Sendable (EpisodeRef) async throws -> [TranscriptParagraph]?)?>(nil)

    public init(
        container: ModelContainer, transport: any FeedTransport = URLSessionFeedFetcher(),
        clock: any ChangeClock = SystemClock(), downloadFolder: DownloadFolder? = nil,
        audioRoute: AudioRoute = AudioRoute()
    ) {
        store = LibraryStore(modelContainer: container)
        search = LibrarySearch(
            container: container, catalogue: store.catalogueChanges, transcripts: store.transcriptChanges)
        self.transport = transport
        self.clock = clock
        self.downloadFolder = downloadFolder
        self.audioRoute = audioRoute
    }

    // MARK: - Following

    /// Follows the feed at `input`, which may lack a scheme or use `feed://`.
    public func follow(_ input: String) async -> FollowResult {
        let read: ReadFeed
        switch await readFeed(input, purpose: "follow") {
        case .success(let feed): read = feed
        case .failure(let problem): return .failed(problem.reason)
        }
        let feed = read.feed
        do {
            let validators = Validators(etag: read.fetched.etag, lastModified: read.fetched.lastModified)
            let now = clock.now().millisecondsSinceEpoch
            guard try await store.addShow(feed, feedURL: read.feedURL, validators: validators, now: now) else {
                return .alreadyFollowed(showID: feed.id.value)
            }
        } catch {
            return .failed("The show could not be saved.")
        }
        SonicLog.feed.info(
            "followed \(feed.title ?? read.feedURL, privacy: .public) (\(feed.id.value, privacy: .public), \(feed.items.count) episodes)"
        )
        return .followed(showID: feed.id.value, title: feed.title)
    }

    /// Reads the feed at `input` without following it, for a show's page before
    /// it is followed (a search result). Nothing is stored.
    public func preview(_ input: String) async -> PreviewResult {
        switch await readFeed(input, purpose: "preview") {
        case .success(let read): .preview(FeedPreview(read.feed, feedURL: read.feedURL))
        case .failure(let problem): .failed(problem.reason)
        }
    }

    /// The same without its episodes: only the top of the feed is fetched. For naming a
    /// show of which nothing but the address is known, as one that another recommends.
    public func previewHead(_ feedURL: String) async -> PreviewResult {
        do {
            let head = try await transport.fetchHead(feedURL)
            return .preview(FeedPreview(try FeedReader.read(head, feedURL: feedURL), feedURL: feedURL))
        } catch let error as FeedFetchError {
            return .failed(error.message)
        } catch {
            return .failed("The feed could not be read.")
        }
    }

    /// A feed fetched and read, and the address to follow it at.
    private struct ReadFeed {
        let feed: Feed
        let fetched: FetchedFeed
        /// The address asked for, or the new one when the feed has moved for good.
        let feedURL: String
    }

    /// Why a feed could not be read; `reason` is written to be shown.
    private struct FeedProblem: Error {
        let reason: String
    }

    /// Fetches and reads the feed at `input` (normalised as typed addresses are).
    private func readFeed(_ input: String, purpose: StaticString) async -> Result<ReadFeed, FeedProblem> {
        guard let url = FeedAddress.normalise(input) else {
            return .failure(FeedProblem(reason: "That is not a web address."))
        }
        let fetched: FetchedFeed
        do {
            guard case .fetched(let feed) = try await transport.fetch(url, etag: nil, lastModified: nil) else {
                return .failure(FeedProblem(reason: "The server sent nothing to read."))
            }
            fetched = feed
        } catch {
            SonicLog.feed.warning(
                "\(purpose): could not fetch \(url, privacy: .public): \(error.message, privacy: .public)")
            return .failure(FeedProblem(reason: "Could not download the feed: \(error.message)"))
        }

        // A feed that has moved for good is followed at its new address.
        let feedURL = fetched.movedPermanently ? fetched.finalURL : url
        do {
            return .success(
                ReadFeed(feed: try FeedReader.read(fetched.bytes, feedURL: feedURL), fetched: fetched, feedURL: feedURL)
            )
        } catch {
            SonicLog.feed.warning(
                "\(purpose): \(url, privacy: .public) is not a feed (\(error.kind.rawValue, privacy: .public))")
            return .failure(
                FeedProblem(
                    reason: error.kind == .notRSS ? "That page is not a podcast feed." : "The feed could not be read."))
        }
    }

    /// Unfollows a show, leaving a removal marker so other devices unfollow it too.
    public func unfollow(_ showID: String) async throws {
        try await store.unfollow(showID, now: clock.now().millisecondsSinceEpoch)
        SonicLog.feed.info("unfollowed \(showID, privacy: .public)")
    }

    /// Follows every show in an OPML file, four at a time; one that fails does
    /// not stop the others.
    public func importOPML(_ data: Data) async throws(OPMLError) -> ImportResult {
        let outlines = try OPML.read(data)
        let results = await inParallel(outlines, limit: 4) { await self.follow($0.feedURL) }
        var followed = 0
        var already = 0
        var failed: [ImportResult.Failure] = []
        for (outline, result) in zip(outlines, results) {
            switch result {
            case .followed: followed += 1
            case .alreadyFollowed: already += 1
            case .failed(let reason): failed.append(.init(name: outline.title ?? outline.feedURL, reason: reason))
            }
        }
        SonicLog.feed.info(
            "OPML import: \(followed) followed, \(already) already followed, \(failed.count) failed")
        return ImportResult(followed: followed, alreadyFollowed: already, failed: failed)
    }

    // MARK: - Refreshing

    /// Checks one show's feed. Failures are recorded on the show; nothing is removed.
    public func refresh(_ showID: String) async -> RefreshResult {
        let state: ShowFetchState
        do {
            guard let found = try await store.fetchState(of: showID) else {
                return RefreshResult(showID: showID, error: "not followed")
            }
            state = found
        } catch {
            return RefreshResult(showID: showID, error: "the library could not be read")
        }

        let result: FetchResult
        do {
            result = try await transport.fetch(state.feedURL, etag: state.etag, lastModified: state.lastModified)
        } catch {
            return await failed(state, reason: error.message)
        }
        guard case .fetched(let fetched) = result else {
            try? await store.recordUnchanged(showID, now: clock.now().millisecondsSinceEpoch)
            return RefreshResult(showID: showID)
        }

        let feed: Feed
        do {
            feed = try FeedReader.read(fetched.bytes, feedURL: state.feedURL)
        } catch {
            return await failed(
                state,
                reason: error.kind == .notRSS
                    ? "the address leads to a page that is not a podcast feed" : "the feed could not be read")
        }

        // A permanent redirect, or the feed's own itunes:new-feed-url, moves the show.
        let movedTo = (fetched.movedPermanently ? fetched.finalURL : nil) ?? feed.newFeedURL
        let newURL = movedTo.flatMap { ExactString($0) == ExactString(state.feedURL) ? nil : $0 }
        do {
            let added = try await store.applyRefresh(
                of: showID, feed: feed, movedTo: newURL,
                validators: Validators(etag: fetched.etag, lastModified: fetched.lastModified),
                now: clock.now().millisecondsSinceEpoch)
            guard let added else { return RefreshResult(showID: showID, error: "not followed") }
            if let newURL {
                SonicLog.feed.info("\(state.feedURL, privacy: .public) moved to \(newURL, privacy: .public)")
            }
            SonicLog.feed.debug("refreshed \(showID, privacy: .public): \(added.count) new")
            return RefreshResult(showID: showID, newGuids: added)
        } catch {
            return RefreshResult(showID: showID, error: "the library could not be saved")
        }
    }

    /// Checks every followed show. Results come in the order the shows were followed.
    public func refreshAll(parallel: Int = 4) async -> [RefreshResult] {
        guard let ids = try? await store.followedShowIDs() else { return [] }
        return await refresh(ids, parallel: parallel)
    }

    /// Checks these shows, `parallel` at a time: feeds live on different
    /// servers, so waiting on one need not hold up the rest. Results come in the
    /// order given.
    public func refresh(_ ids: [String], parallel: Int = 4) async -> [RefreshResult] {
        let results = await inParallel(ids, limit: parallel) { await self.refresh($0) }
        let failures = results.filter { $0.error != nil }.count
        SonicLog.feed.info(
            "checked \(results.count) shows: \(results.map(\.newGuids.count).reduce(0, +)) new episodes, \(failures) failed"
        )
        return results
    }

    /// Makes the next check read every feed whole, also those that have not
    /// changed. False when that could not be saved.
    func readFeedsWhole() async -> Bool {
        do {
            try await store.forgetValidators()
            return true
        } catch {
            return false
        }
    }

    // MARK: - Progress

    /// Sets an episode's played state and position.
    public func setProgress(
        showID: String, episodeGuid: String, positionSec: Int64, durationSec: Int64?, played: Bool
    ) async throws {
        try await store.setProgress(
            showID: showID, episodeGuid: episodeGuid, positionSec: positionSec, durationSec: durationSec,
            played: played, now: clock.now().millisecondsSinceEpoch)
    }

    private func failed(_ state: ShowFetchState, reason: String) async -> RefreshResult {
        SonicLog.feed.warning("refresh of \(state.feedURL, privacy: .public) failed: \(reason, privacy: .public)")
        try? await store.recordFailure(state.showID, reason: reason, now: clock.now().millisecondsSinceEpoch)
        return RefreshResult(showID: state.showID, error: reason)
    }
}

/// Runs `work` over `items`, at most `limit` at once, and returns the results in
/// the items' order.
package func inParallel<Item: Sendable, Result: Sendable>(
    _ items: [Item], limit: Int, _ work: @escaping @Sendable (Item) async -> Result
) async -> [Result] {
    await withTaskGroup(of: (Int, Result).self) { group in
        var results = [Result?](repeating: nil, count: items.count)
        var next = 0
        func startNext() {
            guard next < items.count else { return }
            let index = next
            let item = items[index]
            group.addTask { (index, await work(item)) }
            next += 1
        }
        for _ in 0..<max(1, limit) { startNext() }
        for await (index, result) in group {
            results[index] = result
            startNext()
        }
        return results.map { $0! }
    }
}
