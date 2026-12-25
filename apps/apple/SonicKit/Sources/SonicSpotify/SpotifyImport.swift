import Foundation
import Observation
import SonicDirectory
import SonicLibrary
import SonicModel

/// What an import came to.
public struct ImportSummary: Sendable, Equatable {
    /// A show that could not be followed. The reason is written to be shown.
    public struct Failure: Sendable, Equatable, Identifiable {
        public let show: SpotifyShow
        public let feedURL: String
        public let reason: String

        public var id: String { show.id }
    }

    public internal(set) var followed = 0
    public internal(set) var alreadyFollowed = 0
    public internal(set) var failures: [Failure] = []
    /// The playlist of saved episodes; nil when none were to be added.
    public internal(set) var playlist: ImportedPlaylist?
    /// Why the playlist could not be made, written to be shown.
    public internal(set) var playlistFailure: String?

    /// Nothing done yet.
    public init() {}
}

/// The Spotify import, from reading the owner's Spotify library to following
/// its shows here, as a session the owner steers. A port of `session.py` in
/// tools/, which works on the same rules (`Matching`).
///
/// The library is read once. Then each show is looked for in the podcast
/// directory, one after another since the directory wants few requests a minute,
/// and its saved episodes are looked for in the feed that was found. All of it
/// can be reviewed and changed meanwhile. Nothing reaches the library before
/// `importSelection`.
@MainActor
@Observable
public final class SpotifyImport {
    public enum Phase: Equatable {
        /// Reading the Spotify library: how much so far.
        case reading(shows: Int, episodes: Int)
        /// Spotify did not give the library.
        case failed(SpotifyError)
        /// Finding feeds, and the owner's review.
        case review
        /// Following shows and making the playlist.
        case importing(done: Int, of: Int)
        case finished(ImportSummary)
    }

    /// What to bring over.
    public struct Options: Sendable, Equatable {
        public var shows: Bool
        public var episodes: Bool

        public init(shows: Bool = true, episodes: Bool = true) {
            self.shows = shows
            self.episodes = episodes
        }
    }

    /// Feeds read at once, and shows followed at once: they are on different servers.
    private static let parallel = 4
    /// How often a busy directory is asked again for one show, and after how long.
    private static let busyRetries = 2
    private static let busyPause: Duration = .seconds(60)

    public private(set) var phase = Phase.reading(shows: 0, episodes: 0)
    /// Followed shows in Spotify's order, then the others that saved episodes are from.
    public private(set) var shows: [ImportShow] = []
    /// Saved episodes, most recently saved first, as they will be in the playlist.
    public private(set) var episodes: [ImportEpisode] = []
    /// The name the playlist of saved episodes will have.
    public var playlistName: String

    private let spotify: any SpotifyLibrary
    private let directory: any PodcastDirectory
    private let library: Library
    private let options: Options
    private let pause: @Sendable (Duration) async throws -> Void
    /// Reading the library and finding feeds.
    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private var matching: [String: Task<Void, Never>] = [:]
    /// Feeds read this session, by the address asked for.
    @ObservationIgnored private var previews: [String: FeedPreview] = [:]
    private let slots = Slots(SpotifyImport.parallel)

    public convenience init(
        spotify: any SpotifyLibrary, directory: any PodcastDirectory, library: Library, options: Options = Options()
    ) {
        self.init(spotify: spotify, directory: directory, library: library, options: options) {
            try await Task.sleep(for: $0)
        }
    }

    /// `pause` is for tests.
    init(
        spotify: any SpotifyLibrary, directory: any PodcastDirectory, library: Library, options: Options = Options(),
        pause: @escaping @Sendable (Duration) async throws -> Void
    ) {
        self.spotify = spotify
        self.directory = directory
        self.library = library
        self.options = options
        self.pause = pause
        playlistName = Self.playlistName(on: .now)
    }

    /// `Spotify, 19 Dec 2026`: the source and the day of the import, as the
    /// terminal import names it. The months are English in every locale.
    static func playlistName(on date: Date, calendar: Calendar = .current) -> String {
        let months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = calendar.timeZone
        let day = gregorian.dateComponents([.year, .month, .day], from: date)
        return "Spotify, \(day.day!) \(months[day.month! - 1]) \(day.year!)"
    }

    // MARK: - Reading the library and finding feeds

    /// Reads the Spotify library, then finds feeds. Also tries again after a failure.
    public func start() {
        work?.cancel()
        phase = .reading(shows: 0, episodes: 0)
        work = Task { await readLibrary() }
    }

    /// Stops whatever is under way, except an import: that finishes.
    public func cancel() {
        work?.cancel()
        matching.values.forEach { $0.cancel() }
    }

    private func readLibrary() async {
        let followed: [SpotifyShow]
        let saved: [SpotifyEpisode]
        do {
            followed =
                options.shows
                ? try await spotify.followedShows { [weak self] in await self?.found(shows: $0) } : []
            saved =
                options.episodes
                ? try await spotify.savedEpisodes { [weak self] in await self?.found(episodes: $0) } : []
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled else { return }
            SonicLog.spotify.error("the library could not be read: \(String(describing: error), privacy: .public)")
            phase = .failed(error as? SpotifyError ?? SpotifyError(.failed, error.localizedDescription))
            return
        }
        guard !Task.isCancelled else { return }

        shows = followed.map { ImportShow($0, isFollowed: true) }
        var byID = Dictionary(shows.map { (ExactString($0.id), $0) }, uniquingKeysWith: { first, _ in first })
        episodes = saved.map(ImportEpisode.init)
        for entry in episodes {
            let key = ExactString(entry.episode.show.id)
            // A saved episode's show need not be followed.
            let show = byID[key] ?? ImportShow(entry.episode.show, isFollowed: false)
            if byID.updateValue(show, forKey: key) == nil { shows.append(show) }
            show.episodes.append(entry)
        }
        phase = .review
        await findFeeds()
    }

    private func found(shows count: Int) {
        if case .reading(_, let episodes) = phase { phase = .reading(shows: count, episodes: episodes) }
    }

    private func found(episodes count: Int) {
        if case .reading(let shows, _) = phase { phase = .reading(shows: shows, episodes: count) }
    }

    /// Looks for every show nobody has looked for yet, one at a time.
    private func findFeeds() async {
        for show in shows where show.search == .waiting {
            await search(show.show.name, for: show)
            if Task.isCancelled { return }
        }
    }

    /// Looks in the directory for a show by its name, or by other words the owner
    /// typed. The best close match is taken only while nothing is chosen; the rest
    /// are there to pick from.
    public func search(_ terms: String, for show: ImportShow) async {
        show.searches += 1
        let current = show.searches
        show.search = .searching
        let answer = await ask(terms)
        // A newer search owns the results now.
        guard current == show.searches, !Task.isCancelled else { return }
        switch answer {
        case .success(let results):
            show.candidates = Matching.rank(results, for: show.show)
            show.search = .done
            decide(show, taken: Matching.taken(from: show.candidates))
        case .failure(let error):
            show.search = .failed(error.message)
            decide(show, taken: nil)
        }
    }

    /// Settles a show nothing was chosen for yet, and one the directory had
    /// nothing for before.
    private func decide(_ show: ImportShow, taken: ShowCandidate?) {
        switch show.choice {
        case .undecided: break
        case .noneFound where taken != nil: break
        default: return
        }
        choose(taken.map { .feed(ChosenFeed($0, source: .directory)) } ?? .noneFound, for: show)
        SonicLog.spotify.info(
            "\(show.show.name, privacy: .private): \(show.feed?.url ?? "no feed found", privacy: .private)")
    }

    /// Asks the directory, waiting out a busy one.
    private func ask(_ terms: String) async -> Result<[DirectoryShow], DirectoryError> {
        let terms = terms.trimmingWhitespace
        guard !terms.isEmpty else { return .success([]) }
        for attempt in 0... {
            do {
                return .success(try await directory.search(terms))
            } catch {
                guard error.kind == .busy, attempt < Self.busyRetries, (try? await pause(Self.busyPause)) != nil
                else { return .failure(error) }
            }
        }
        return .success([])
    }

    /// Shows whose search failed, such as while offline.
    public var failedSearches: [ImportShow] {
        shows.filter { if case .failed = $0.search { $0.feed == nil } else { false } }
    }

    /// Looks again for the shows whose search failed.
    public func searchFailedAgain() {
        for show in failedSearches { show.search = .waiting }
        let earlier = work
        work = Task {
            await earlier?.value
            await findFeeds()
        }
    }

    // MARK: - The owner's choices

    /// Uses a directory result the owner picked.
    public func choose(_ candidate: ShowCandidate, for show: ImportShow) {
        choose(.feed(ChosenFeed(candidate, source: .picked)), for: show)
    }

    /// Leaves a show without a feed, by the owner's choice.
    public func chooseNone(for show: ImportShow) {
        choose(.noneWanted, for: show)
    }

    /// Looks for a show with what the owner typed or pasted: other words, which only
    /// bring other results to pick from, or a feed address or Apple Podcasts link,
    /// which is used at once. Returns why it leads nowhere, or nil.
    public func find(_ input: String, for show: ImportShow) async -> String? {
        switch SearchInput.classify(input) {
        case .empty:
            return nil
        case .terms(let terms):
            await search(terms, for: show)
            return nil
        case .feed(let address):
            return await use(address: address, for: show)
        case .apple(let id):
            show.choices += 1
            let current = show.choices
            do {
                guard let result = try await directory.lookup(id) else {
                    return "That show has no public feed, so Sonic cannot follow it."
                }
                // Something else was chosen meanwhile.
                guard current == show.choices else { return nil }
                let found = Matching.rank([result], for: show.show)
                show.candidates = found + show.candidates.filter { $0.id != result.id }
                choose(found[0], for: show)
                return nil
            } catch {
                return error.message
            }
        case .spotifyShow, .spotifyEpisode, .unsupported:
            return "Type a show’s name, or paste a feed address or an Apple Podcasts link."
        }
    }

    /// Uses a feed address the owner pasted. Returns why it cannot be used, or nil.
    public func use(address: String, for show: ImportShow) async -> String? {
        show.choices += 1
        let current = show.choices
        switch await library.preview(address) {
        case .failed(let reason): return reason
        case .preview(let preview):
            // Something else was chosen while the feed was read.
            guard current == show.choices else { return nil }
            previews[preview.feedURL] = preview
            choose(.feed(ChosenFeed(pasted: preview)), for: show)
            return nil
        }
    }

    private func choose(_ choice: ImportShow.Choice, for show: ImportShow) {
        show.choices += 1
        show.choice = choice
        // No use looking any more for a show the owner has settled.
        if show.search == .waiting && choice != .undecided { show.search = .done }
        matchEpisodes(of: show)
    }

    // MARK: - Finding saved episodes

    /// Finds a show's saved episodes in the feed now chosen for it.
    private func matchEpisodes(of show: ImportShow) {
        matching.removeValue(forKey: show.id)?.cancel()
        guard !show.episodes.isEmpty else { return }
        guard let feed = show.feed else {
            for entry in show.episodes { entry.status = .unmatched(.noFeed) }
            return
        }
        for entry in show.episodes { entry.status = .waiting }
        let current = show.choices
        let task = Task {
            let preview = await slots.run { await read(feed.url) }
            guard !Task.isCancelled, current == show.choices else { return }
            switch preview {
            case .failed(let reason):
                for entry in show.episodes { entry.status = .unmatched(.feedUnreadable(reason)) }
            case .preview(let preview):
                let found = await Self.matches(for: show.episodes.map(\.episode), in: preview)
                guard !Task.isCancelled, current == show.choices else { return }
                for (entry, match) in zip(show.episodes, found) {
                    entry.status = match.map { .matched($0) } ?? .unmatched(.notInFeed)
                }
            }
        }
        matching[show.id] = task
    }

    private func read(_ url: String) async -> PreviewResult {
        if let known = previews[url] { return .preview(known) }
        guard !Task.isCancelled else { return .failed("Cancelled.") }
        let result = await library.preview(url)
        if case .preview(let preview) = result { previews[url] = preview }
        return result
    }

    /// Off the main actor: a feed can hold thousands of episodes.
    private nonisolated static func matches(
        for episodes: [SpotifyEpisode], in feed: FeedPreview
    ) async -> [ImportEpisode.Match?] {
        let titles = Matching.FeedTitles(feed.episodes.lazy.map { ($0.title, $0.publishedAt) })
        return episodes.map { episode in
            Matching.item(for: episode, in: titles).map { index in
                let item = feed.episodes[index]
                return ImportEpisode.Match(
                    ref: EpisodeRef(showID: feed.showID, guid: item.id),
                    details: EpisodeCache(
                        title: item.title ?? episode.name, showTitle: feed.title ?? episode.show.name,
                        feedURL: feed.feedURL, enclosureURL: item.enclosureURL,
                        publishedAt: item.publishedAt?.millisecondsSinceEpoch, durationSec: item.durationSec),
                    hasSameTitle: FoldedTitle(item.title ?? "") == FoldedTitle(episode.name))
            }
        }
    }

    // MARK: - What the import will do

    /// Shows whose feed, or whose episodes' places in it, are still being looked for.
    public var unsettledCount: Int { shows.count { !$0.isSettled } }
    public var showsToFollow: [ImportShow] { shows.filter(\.willBeFollowed) }
    public var episodesToAdd: [ImportEpisode] { episodes.filter(\.willBeAdded) }
    /// Followed shows that cannot come along: no feed is known for them.
    public var showsWithoutFeed: [ImportShow] { shows.filter { $0.isFollowed && $0.isIncluded && $0.feed == nil } }
    /// Saved episodes that cannot come along.
    public var unmatchedEpisodes: [ImportEpisode] {
        episodes.filter { if case .unmatched = $0.status { true } else { false } }
    }
    /// Whether there is anything to import, everything is settled, and the playlist's name will do.
    public var canImport: Bool {
        guard phase == .review, unsettledCount == 0 else { return false }
        let adds = !episodesToAdd.isEmpty
        return (adds || !showsToFollow.isEmpty) && (!adds || PlaylistName.cleaned(playlistName) != nil)
    }

    // MARK: - Importing

    /// Follows the included shows, then makes a playlist of the included saved
    /// episodes. A show that fails does not stop the rest.
    public func importSelection() async {
        guard canImport else { return }
        await run(
            showsToFollow.compactMap { show in show.feed.map { (show.show, $0.url) } }, makingPlaylist: true,
            onto: ImportSummary())
    }

    /// Tries again what failed in the import that finished.
    public func retryFailures() async {
        guard case .finished(var summary) = phase else { return }
        let failed = summary.failures.map { ($0.show, $0.feedURL) }
        let needsPlaylist = summary.playlistFailure != nil
        summary.failures = []
        summary.playlistFailure = nil
        await run(failed, makingPlaylist: needsPlaylist, onto: summary)
    }

    /// Notes that the owner follows these shows on Spotify already: `SpotifySaves` need not
    /// look for them there. One that only a saved episode is from is not followed there yet.
    private func rememberFollowed(_ results: [(show: SpotifyShow, result: FollowResult)]) async {
        let followed = Set(shows.filter(\.isFollowed).map(\.show.id))
        let known = results.compactMap { show, result -> SpotifySaveResult? in
            guard case .followed(let showID, _) = result, followed.contains(show.id) else { return nil }
            return SpotifySaveResult(showID: showID, spotifyID: show.id)
        }
        do {
            try await library.record(known)
        } catch {
            // They are looked for on Spotify then, and followed there a second time, which changes nothing.
            SonicLog.spotify.error("could not note what Spotify has: \(String(describing: error), privacy: .public)")
        }
    }

    private func run(
        _ feeds: [(show: SpotifyShow, url: String)], makingPlaylist: Bool, onto earlier: ImportSummary
    ) async {
        var summary = earlier
        let chosen = makingPlaylist ? episodesToAdd.compactMap(\.match) : []
        let total = feeds.count + (chosen.isEmpty ? 0 : 1)
        phase = .importing(done: 0, of: total)

        let library = library
        let results = await inParallel(feeds, limit: Self.parallel) { feed in
            let result = await library.follow(feed.url)
            await self.advance()
            return result
        }
        await rememberFollowed(zip(feeds, results).map { ($0.show, $1) })
        for (feed, result) in zip(feeds, results) {
            switch result {
            case .followed: summary.followed += 1
            case .alreadyFollowed: summary.alreadyFollowed += 1
            case .failed(let reason):
                summary.failures.append(.init(show: feed.show, feedURL: feed.url, reason: reason))
            }
        }
        if !chosen.isEmpty {
            do {
                summary.playlist = try await library.createPlaylist(
                    named: playlistName, source: "spotify",
                    holding: chosen.map { PlaylistEpisode($0.ref, details: $0.details) })
            } catch {
                SonicLog.spotify.error("the playlist could not be made: \(String(describing: error), privacy: .public)")
                summary.playlistFailure = error.localizedDescription
            }
        }
        SonicLog.spotify.info(
            "imported: \(summary.followed) shows followed, \(summary.alreadyFollowed) already, \(summary.failures.count) failed, \(summary.playlist?.episodeCount ?? 0) episodes"
        )
        phase = .finished(summary)
    }

    private func advance() {
        if case .importing(let done, let total) = phase { phase = .importing(done: done + 1, of: total) }
    }
}

/// Lets a few pieces of work run at once; the rest wait their turn, in order.
@MainActor
private final class Slots {
    private var free: Int
    private var waiting: [CheckedContinuation<Void, Never>] = []

    init(_ count: Int) { free = count }

    func run<Result>(_ work: () async -> Result) async -> Result {
        if free > 0 {
            free -= 1
        } else {
            await withCheckedContinuation { waiting.append($0) }
        }
        // A slot goes straight to the next in line, so nobody can slip in between.
        defer { if waiting.isEmpty { free += 1 } else { waiting.removeFirst().resume() } }
        return await work()
    }
}
