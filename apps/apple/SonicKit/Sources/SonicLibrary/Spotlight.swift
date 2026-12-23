import CoreSpotlight
import CryptoKit
import Foundation
import SonicModel
import SwiftData
import UniformTypeIdentifiers

/// What Spotlight's results stand for: Sonic opens it when one is chosen.
public enum SpotlightItem: Hashable, Sendable {
    case show(String)
    case episode(EpisodeRef)

    /// The result's identifier. A show's id has no colon; an episode's key can have any.
    public var identifier: String {
        switch self {
        case .show(let id): "show:\(id)"
        case .episode(let ref): "episode:\(ref.showID):\(ref.guid)"
        }
    }

    public init?(identifier: String) {
        let parts = identifier.split(separator: ":", maxSplits: 2, omittingEmptySubsequences: false).map(String.init)
        switch parts.first {
        case "show" where parts.count == 2: self = .show(parts[1])
        case "episode" where parts.count == 3: self = .episode(EpisodeRef(showID: parts[1], guid: parts[2]))
        default: return nil
        }
    }
}

/// A show as Spotlight is told about it, with its episodes.
public struct SpotlightShow: Sendable, Equatable {
    public struct Episode: Sendable, Equatable {
        public let guid: String
        public let title: String
        public let publishedAt: Int64?
        public let durationSec: Int64?
    }

    public let showID: String
    public let name: String
    public let author: String?
    public let episodes: [Episode]

    /// Changes with anything Spotlight is told, and stays the same between launches.
    var digest: String {
        var hash = SHA256()
        // Each text by its length first, so that no two lists run together alike.
        func add(_ text: String?) {
            hash.update(data: Data("\(text?.utf8.count ?? -1):\(text ?? "")".utf8))
        }
        add(name)
        add(author)
        for episode in episodes {
            add(episode.guid)
            add(episode.title)
            add(episode.publishedAt.map(String.init))
            add(episode.durationSec.map(String.init))
        }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }
}

/// The index itself: the Mac's, or one that a test looks into.
public protocol SpotlightStore: Sendable {
    /// What `setMark` left, or nil when the Mac has thrown the index away since.
    func mark() async throws -> String?
    func setMark(_ mark: String) async throws
    /// Puts `show` in the place of what the index has of it.
    func replace(_ show: SpotlightShow) async throws
    func remove(showIDs: [String]) async throws
    func removeAll() async throws
}

/// Keeps Spotlight's index of the library: every followed show and its episodes, by
/// title and on this Mac only, as the app's own search has them. It follows the library's changes, some seconds behind, and tells
/// Spotlight only of the shows that differ from what it told last (by a digest of
/// each, kept in the defaults).
public actor SpotlightIndexer {
    private let container: ModelContainer
    private let changes: ChangeBell
    private let store: any SpotlightStore
    /// The defaults' suite; nil for the app's own.
    private let suite: String?
    private let quiet: Duration

    /// Raise it when Spotlight is to be told something else about the same library.
    private static let version = "1"
    private static let digestsKey = "spotlight.shows"

    init(
        container: ModelContainer, changes: ChangeBell, store: any SpotlightStore, suite: String?,
        quiet: Duration
    ) {
        self.container = container
        self.changes = changes
        self.store = store
        self.suite = suite
        self.quiet = quiet
    }

    /// Brings the index up to date, then keeps it so until the task is cancelled.
    public func run() async {
        let (stream, continuation) = AsyncStream.makeStream(of: Void.self, bufferingPolicy: .bufferingNewest(1))
        changes.listen { continuation.yield() }
        await update()
        for await _ in stream {
            // A check of every show saves many times: one look after a while serves them all.
            try? await Task.sleep(for: quiet)
            guard !Task.isCancelled else { return }
            await update()
        }
    }

    /// Tells Spotlight what changed. What fails is tried again with the next change.
    func update() async {
        let defaults = suite.flatMap(UserDefaults.init(suiteName:)) ?? .standard
        do {
            var told = defaults.dictionary(forKey: Self.digestsKey) as? [String: String] ?? [:]
            if try await store.mark() != Self.mark(told) {
                try await store.removeAll()
                told = [:]
            }
            let shows = try read()
            let digests = Dictionary(uniqueKeysWithValues: shows.map { ($0.showID, $0.digest) })
            guard digests != told else { return }
            let gone = told.keys.filter { digests[$0] == nil }
            if !gone.isEmpty { try await store.remove(showIDs: gone) }
            let changed = shows.filter { told[$0.showID] != $0.digest }
            for show in changed { try await store.replace(show) }
            // Last, so that a run cut short is done again.
            try await store.setMark(Self.mark(digests))
            defaults.set(digests, forKey: Self.digestsKey)
            SonicLog.search.info("told Spotlight of \(changed.count) shows, and that \(gone.count) are gone")
        } catch {
            SonicLog.search.error("could not update Spotlight: \(String(describing: error), privacy: .public)")
        }
    }

    /// Stands for everything told; short, as the index keeps 250 bytes at most.
    private static func mark(_ digests: [String: String]) -> String {
        let all = digests.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: "\n")
        return version + ":" + SHA256.hash(data: Data(all.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    private func read() throws -> [SpotlightShow] {
        let context = ModelContext(container)
        var descriptor = FetchDescriptor<Episode>()
        descriptor.propertiesToFetch = [\.showID, \.guid, \.title, \.publishedAt, \.durationSec]
        var episodes: [String: [SpotlightShow.Episode]] = [:]
        for episode in try context.fetch(descriptor) {
            guard let title = episode.title else { continue }
            episodes[episode.showID, default: []].append(
                .init(
                    guid: episode.guid, title: title, publishedAt: episode.publishedAt,
                    durationSec: episode.durationSec))
        }
        return try context.fetch(FetchDescriptor<Show>()).map { show in
            SpotlightShow(
                showID: show.showID, name: show.title ?? show.feedURL, author: show.author,
                // The database gives them in any order, and the digest must not change with it.
                episodes: (episodes[show.showID] ?? []).sorted { ExactString($0.guid) < ExactString($1.guid) })
        }
    }
}

extension Library {
    /// Keeps Spotlight's index of this library, once run.
    public func spotlightIndexer(
        store: any SpotlightStore = SystemSpotlight(), suite: String? = nil, quiet: Duration = .seconds(10)
    ) -> SpotlightIndexer {
        SpotlightIndexer(
            container: self.store.modelContainer, changes: self.store.catalogueChanges, store: store,
            suite: suite, quiet: quiet)
    }
}

/// The Mac's own index. A show and its episodes are one domain in it, so that they go together.
public struct SystemSpotlight: SpotlightStore {
    private let name: String

    /// How many items are handed over at a time: a long-running show has thousands.
    private static let batch = 500

    public init(name: String = "library") { self.name = name }

    // Made when needed: the class is not `Sendable`, and one is as good as another.
    private var index: CSSearchableIndex { CSSearchableIndex(name: name) }

    public func mark() async throws -> String? {
        let state = try await index.fetchLastClientState()
        return state.isEmpty ? nil : String(decoding: state, as: UTF8.self)
    }

    public func setMark(_ mark: String) async throws {
        let index = index
        index.beginBatch()
        try await index.endBatch(withClientState: Data(mark.utf8))
    }

    public func replace(_ show: SpotlightShow) async throws {
        try await index.deleteSearchableItems(withDomainIdentifiers: [show.showID])
        let items = [Self.item(for: show)] + show.episodes.map { Self.item(for: $0, of: show) }
        for start in stride(from: 0, to: items.count, by: Self.batch) {
            try await index.indexSearchableItems(Array(items[start..<min(start + Self.batch, items.count)]))
        }
    }

    public func remove(showIDs: [String]) async throws {
        try await index.deleteSearchableItems(withDomainIdentifiers: showIDs)
    }

    public func removeAll() async throws {
        try await index.deleteAllSearchableItems()
    }

    private static func item(for show: SpotlightShow) -> CSSearchableItem {
        let attributes = CSSearchableItemAttributeSet(contentType: .content)
        attributes.title = show.name
        attributes.displayName = show.name
        attributes.contentDescription = show.author
        return item(.show(show.showID), attributes, in: show)
    }

    private static func item(for episode: SpotlightShow.Episode, of show: SpotlightShow) -> CSSearchableItem {
        let attributes = CSSearchableItemAttributeSet(contentType: .audio)
        attributes.title = episode.title
        attributes.displayName = episode.title
        attributes.contentDescription = show.name
        // "copper bridges" finds "Why bridges hum" of Copper Hour.
        attributes.keywords = [show.name]
        attributes.contentCreationDate = episode.publishedAt.map { Date(timeIntervalSince1970: Double($0) / 1000) }
        attributes.duration = episode.durationSec.map { NSNumber(value: $0) }
        return item(.episode(EpisodeRef(showID: show.showID, guid: episode.guid)), attributes, in: show)
    }

    private static func item(
        _ what: SpotlightItem, _ attributes: CSSearchableItemAttributeSet, in show: SpotlightShow
    ) -> CSSearchableItem {
        let item = CSSearchableItem(
            uniqueIdentifier: what.identifier, domainIdentifier: show.showID, attributeSet: attributes)
        // Items go after a month otherwise.
        item.expirationDate = .distantFuture
        return item
    }
}
