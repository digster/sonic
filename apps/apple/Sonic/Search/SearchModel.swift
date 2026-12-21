import Foundation
import Observation
import SonicDirectory
import SonicLibrary
import SonicModel

/// Search's state: what the field holds, what was found for it, and which
/// found shows are being followed.
///
/// Typing schedules a search after a short pause (`debounce`); each new
/// keystroke cancels the one before, and an answer that arrives after a newer
/// search started is dropped, so the list always matches the field. Return
/// searches at once. The finder runs off the main actor.
@MainActor
@Observable
final class SearchModel {
    /// What the results page shows.
    enum Phase: Equatable {
        /// The field is empty: no search page.
        case idle
        /// The first answer for the field is on its way.
        case searching
        /// The latest answer.
        case found(SearchOutcome)
        /// The latest search failed; the message says why and what to do.
        case failed(String)
    }

    /// The search field's text.
    var text = "" {
        didSet { if text != oldValue { schedule(after: debounce) } }
    }
    private(set) var phase: Phase = .idle
    /// A newer answer is on its way while an older one is shown.
    private(set) var isRefreshing = false
    /// Found shows being followed right now, by feed address.
    private(set) var following: Set<String> = []
    /// Shows followed from search in this session: feed address to show id. A
    /// feed that moved is stored at its new address, so the library alone
    /// cannot always tell that a result is followed.
    private(set) var followedFeeds: [String: String] = [:]

    /// Whether the field holds anything: the results page replaces the detail pane.
    var isActive: Bool { SearchInput.classify(text) != .empty }

    private let find: @Sendable (SearchInput) async throws(DirectoryError) -> SearchOutcome
    private let debounce: Duration
    private var task: Task<Void, Never>?
    /// Bumped by every search, so a late answer can tell it is stale.
    private var generation = 0

    init(
        debounce: Duration = .milliseconds(350),
        find: @escaping @Sendable (SearchInput) async throws(DirectoryError) -> SearchOutcome
    ) {
        self.debounce = debounce
        self.find = find
    }

    /// Search on the network: the iTunes directory and Spotify's pages.
    convenience init(finder: ShowFinder = ShowFinder()) {
        self.init { input throws(DirectoryError) in try await finder.find(input) }
    }

    /// Searches for the field's text now (Return in the field).
    func submit() {
        schedule(after: .zero)
    }

    /// Searches again after a failure.
    func retry() {
        schedule(after: .zero)
    }

    /// Empties the field, which closes the results page.
    func clear() {
        text = ""
    }

    private func schedule(after delay: Duration) {
        task?.cancel()
        generation += 1
        let current = generation
        let input = SearchInput.classify(text)
        guard input != .empty else {
            phase = .idle
            isRefreshing = false
            return
        }
        if case .found = phase {
            isRefreshing = true  // keep the last answer on screen until the next arrives
        } else {
            phase = .searching
        }
        let find = find
        task = Task {
            if delay > .zero {
                try? await Task.sleep(for: delay)
                if Task.isCancelled { return }
            }
            let phase: Phase
            do throws(DirectoryError) {
                phase = .found(try await find(input))
            } catch {
                SonicLog.search.notice("search failed: \(error.message, privacy: .public)")
                phase = .failed(error.message)
            }
            // A newer search owns the page now.
            guard current == self.generation else { return }
            self.phase = phase
            self.isRefreshing = false
        }
    }

    // MARK: - Following found shows

    /// Marks `feedURL` as being followed; false when it already is.
    func beginFollowing(_ feedURL: String) -> Bool {
        following.insert(feedURL).inserted
    }

    /// Records how following `feedURL` ended.
    func endFollowing(_ feedURL: String, _ result: FollowResult) {
        following.remove(feedURL)
        switch result {
        case .followed(let showID, _), .alreadyFollowed(let showID): followedFeeds[feedURL] = showID
        case .failed: break
        }
    }
}

/// Which found shows are in the library, by feed address: the library's own
/// addresses, and shows followed from search whose feed has since moved.
struct FollowedShows {
    private let byFeed: [String: String]
    private let ids: Set<String>
    private let fromSearch: [String: String]

    init(library: [(feedURL: String, showID: String)], followedFromSearch: [String: String]) {
        byFeed = Dictionary(library.map { ($0.feedURL, $0.showID) }, uniquingKeysWith: { first, _ in first })
        ids = Set(library.map(\.showID))
        fromSearch = followedFromSearch
    }

    /// The followed show's id for a feed address, or nil when it is not followed.
    /// A show followed from search and later unfollowed is not followed.
    func showID(forFeed feedURL: String) -> String? {
        if let id = byFeed[feedURL] { return id }
        if let id = fromSearch[feedURL], ids.contains(id) { return id }
        return nil
    }
}

extension SearchModel {
    /// A search that never touches the network, for the test host and previews:
    /// it finds nothing.
    static func offline() -> SearchModel {
        SearchModel { input in
            if case .terms(let terms) = input { return .shows([], .search(terms)) }
            return .nothing
        }
    }
}
