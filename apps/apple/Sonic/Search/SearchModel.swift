import Foundation
import Observation
import SonicDirectory
import SonicLibrary
import SonicModel

/// Search's state: what the field holds, what was found for it in the library and
/// in the directory, the searches made last, and which found shows are being followed.
///
/// The library is looked through with every keystroke. Typing schedules a search
/// of the directory after a short pause (`debounce`); each new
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

    /// Which kind of thing the results page lists.
    enum Scope: CaseIterable {
        case all, shows, episodes, moments
    }

    /// The search field's text.
    var text = "" {
        didSet {
            guard text != oldValue else { return }
            if isActive != (SearchInput.classify(oldValue) != .empty) { onActiveChange?() }
            // An emptied field starts over, with everything listed.
            if !isActive {
                scope = .all
                filter = EpisodeFilter()
            }
            schedule(after: debounce)
            lookInLibrary()
        }
    }
    var scope = Scope.all
    /// Narrows the episodes, while they are what is listed.
    var filter = EpisodeFilter() {
        didSet { if filter != oldValue { lookInLibrary() } }
    }
    /// What the library has; nil until it has been looked through, and for a
    /// pasted link, which is not looked for in it.
    private(set) var library: LibraryFound?
    /// The searches made last, latest first, offered while the field is empty.
    private(set) var recent: [String]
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

    /// Runs when a search begins or ends.
    @ObservationIgnored var onActiveChange: (@MainActor () -> Void)?

    private let find: @Sendable (SearchInput) async throws(DirectoryError) -> SearchOutcome
    private let look: @Sendable (LibraryQuery) async -> LibraryFound?
    private let defaults: UserDefaults?
    private let debounce: Duration
    private var task: Task<Void, Never>?
    private var libraryTask: Task<Void, Never>?
    /// Bumped by every search, so a late answer can tell it is stale.
    private var generation = 0

    private static let recentKey = "search.recent"

    /// `defaults` keeps the searches made last; without it they go with the app.
    init(
        debounce: Duration = .milliseconds(350), defaults: UserDefaults? = nil,
        library: @escaping @Sendable (LibraryQuery) async -> LibraryFound? = { _ in nil },
        find: @escaping @Sendable (SearchInput) async throws(DirectoryError) -> SearchOutcome
    ) {
        self.debounce = debounce
        self.defaults = defaults
        self.find = find
        look = library
        recent = defaults?.stringArray(forKey: Self.recentKey) ?? []
    }

    /// Search in the library and on the network: the iTunes directory and Spotify's pages.
    convenience init(finder: ShowFinder, library: LibrarySearch, defaults: UserDefaults) {
        self.init(defaults: defaults, library: { await library.find($0) }) { input throws(DirectoryError) in
            try await finder.find(input)
        }
    }

    /// Searches for the field's text now (Return in the field).
    func submit() {
        remember()
        schedule(after: .zero)
    }

    // MARK: - In the library

    /// Looks through the library again: the words, the filter or the library changed.
    func lookInLibrary() {
        libraryTask?.cancel()
        // A pasted link means one show, which the directory finds.
        guard case .terms = SearchInput.classify(text) else {
            library = nil
            return
        }
        let query = LibraryQuery(text: text, filter: filter)
        let look = look
        libraryTask = Task {
            let found = await look(query)
            if !Task.isCancelled { library = found }
        }
    }

    // MARK: - Searches made last

    /// Keeps the field's text among them. Typing alone does not: every half-typed
    /// word would be kept. A pasted link is not kept either.
    func remember() {
        guard case .terms = SearchInput.classify(text) else { return }
        setRecent(RecentSearches.adding(text, to: recent))
    }

    func forgetRecent() { setRecent([]) }

    private func setRecent(_ searches: [String]) {
        guard searches != recent else { return }
        recent = searches
        defaults?.set(searches, forKey: Self.recentKey)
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

    /// Whether the show was followed from these results, where it should stay with its new label.
    func isFromSearch(_ feedURL: String) -> Bool { fromSearch[feedURL] != nil }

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
    /// it finds nothing outside `library`.
    static func offline(library: LibrarySearch? = nil) -> SearchModel {
        SearchModel(library: { await library?.find($0) }) { input in
            if case .terms(let terms) = input { return .shows([], .search(terms)) }
            return .nothing
        }
    }
}
