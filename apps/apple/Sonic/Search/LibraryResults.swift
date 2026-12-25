import SonicDirectory
import SonicLibrary
import SonicModel
import SwiftData
import SwiftUI

/// What words find: the library's shows, the episodes of all of them, and moments
/// (bookmarks' notes and transcripts), then the directory's shows. The bar at the
/// top chooses which of these are listed, and narrows the episodes.
struct LibraryResults: View {
    @Environment(AppModel.self) private var model
    @Query private var shows: [Show]
    @Query private var bookmarks: [Bookmark]
    let found: LibraryFound
    /// How many episodes are listed, once they are all that is: the rest on demand.
    @State private var limit = Self.page

    private static let page = 200
    /// How many of a kind are listed among everything; "See All" lists the rest.
    private static let amongAll = (shows: 3, episodes: 5, moments: 3)

    var body: some View {
        let content = content
        WithEpisodes(content.refs) { index in
            // A page with no list on it does not fill the pane by itself, and the bar would float with it.
            page(content, index)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .safeAreaInset(edge: .top, spacing: 0) { SearchScopeBar() }
        .onChange(of: found.query) { limit = Self.page }
    }

    /// What is listed, once the scope has had its say.
    private struct Content {
        var shows: [Show] = []
        var episodes: [EpisodeRef] = []
        var moments: [Moment] = []
        var newShows: [DirectoryShow] = []
        /// Whether there is more of a kind than is listed.
        var hasMore = (shows: false, episodes: false, moments: false)

        var refs: [EpisodeRef] { HistoryRows.distinct(episodes + moments.map(\.ref)) }
        var isEmpty: Bool { shows.isEmpty && episodes.isEmpty && moments.isEmpty }
    }

    private var content: Content {
        let scope = model.search.scope
        let isAll = scope == .all
        var content = Content()
        if isAll || scope == .shows {
            let ids = isAll ? Array(found.showIDs.prefix(Self.amongAll.shows)) : found.showIDs
            let byID = Dictionary(shows.map { ($0.showID, $0) }) { first, _ in first }
            content.shows = ids.compactMap { byID[$0] }
            content.hasMore.shows = ids.count < found.showIDs.count
            content.newShows = newShows
        }
        if isAll || scope == .episodes {
            content.episodes = Array(found.episodes.prefix(isAll ? Self.amongAll.episodes : limit))
            content.hasMore.episodes = content.episodes.count < found.episodes.count
        }
        if isAll || scope == .moments {
            let byID = Dictionary(bookmarks.map { ($0.bookmarkID, $0) }) { first, _ in first }
            let moments =
                found.bookmarkIDs.compactMap { byID[$0].map(Moment.marked) } + found.transcripts.map(Moment.said)
            content.moments = isAll ? Array(moments.prefix(Self.amongAll.moments)) : moments
            content.hasMore.moments = content.moments.count < moments.count
        }
        return content
    }

    /// What the directory adds: not a show the library has, unless it was followed
    /// right here, where it says so.
    private var newShows: [DirectoryShow] {
        guard case .found(.shows(let shows, _)) = model.search.phase else { return [] }
        let followed = followed
        return shows.filter { followed.showID(forFeed: $0.feedURL) == nil || followed.isFromSearch($0.feedURL) }
    }

    private var followed: FollowedShows {
        FollowedShows(library: shows.map { ($0.feedURL, $0.showID) }, followedFromSearch: model.search.followedFeeds)
    }

    @ViewBuilder private func page(_ content: Content, _ index: EpisodeIndex) -> some View {
        let search = model.search
        let asksDirectory = search.scope == .all || search.scope == .shows
        if !content.isEmpty || !content.newShows.isEmpty {
            list(content, index)
        } else if asksDirectory {
            // With nothing of the library's to show, how the directory is doing has the whole page.
            switch search.phase {
            case .failed(let message): SearchFailedView(message: message)
            case .found: ContentUnavailableView.search(text: search.text)
            case .idle, .searching: SearchingView()
            }
        } else if search.scope == .episodes, !search.filter.isEmpty {
            ContentUnavailableView {
                Label("No Episode Passes These Filters", systemImage: "line.3.horizontal.decrease.circle")
            } actions: {
                Button("Clear Filters") { search.filter = EpisodeFilter() }
            }
        } else if search.scope == .moments {
            ContentUnavailableView(
                "No Bookmark or Transcript Has These Words", systemImage: "text.quote",
                description: Text("A transcript is searched once you have opened it."))
        } else {
            ContentUnavailableView.search(text: search.text)
        }
    }

    private func list(_ content: Content, _ index: EpisodeIndex) -> some View {
        let search = model.search
        let terms = SearchTerms(found.query.text)
        return List {
            if !content.shows.isEmpty {
                Section {
                    ForEach(content.shows) { show in
                        NavigationLink(value: Route.show(show.showID)) { FoundShowRow(show: show) }
                    }
                } header: {
                    SearchSectionHeader(title: "Your Shows", seeAll: content.hasMore.shows ? .shows : nil)
                }
            }
            if !content.episodes.isEmpty {
                Section {
                    ForEach(content.episodes, id: \.self) { ref in
                        NavigationLink(value: Route.episode(showID: ref.showID, guid: ref.guid)) {
                            KeyedEpisodeRow(ref: ref, episode: index.summary(ref), isSaved: index.isSaved(ref))
                        }
                        .contextMenu {
                            if let episode = index.summary(ref) { EpisodeMenu(episode: episode) }
                        }
                    }
                    if search.scope == .episodes, content.hasMore.episodes {
                        Button("Show More") { limit += Self.page }
                            .buttonStyle(.themedLink)
                    }
                } header: {
                    SearchSectionHeader(
                        title: "Episodes",
                        seeAll: search.scope == .all && content.hasMore.episodes ? .episodes : nil)
                }
            }
            if !content.moments.isEmpty {
                Section {
                    ForEach(content.moments) { moment in
                        MomentRow(moment: moment, episode: index.summary(moment.ref), terms: terms)
                    }
                } header: {
                    SearchSectionHeader(title: "Moments", seeAll: content.hasMore.moments ? .moments : nil)
                }
            }
            if search.scope == .all || search.scope == .shows {
                Section("New Shows") { directory(content.newShows) }
            }
        }
    }

    /// The directory's shows under the library's results, or how its search is doing.
    @ViewBuilder private func directory(_ shows: [DirectoryShow]) -> some View {
        let followed = followed
        ForEach(shows) { show in
            let id = followed.showID(forFeed: show.feedURL)
            NavigationLink(value: id.map(Route.show) ?? .preview(.init(feedURL: show.feedURL, listing: show))) {
                DirectoryShowRow(show: show, followedID: id)
            }
        }
        if shows.isEmpty {
            switch model.search.phase {
            case .failed(let message):
                HStack {
                    Text(message).foregroundStyle(.secondary)
                    Spacer()
                    Button("Try Again") { model.search.retry() }
                }
            case .found:
                Text("The directory has no other shows for this.").foregroundStyle(.secondary)
            case .idle, .searching:
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Searching…").foregroundStyle(.secondary)
                }
            }
        }
    }
}

/// What the results page lists, and the filter while that is episodes.
private struct SearchScopeBar: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var search = model.search
        HStack {
            Picker("Show", selection: $search.scope) {
                ForEach(SearchModel.Scope.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            Spacer()
            if search.scope == .episodes { EpisodeFilterMenu(filter: $search.filter) }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 8)
        .background(.bar)
        .overlay(alignment: .bottom) { Divider() }
    }
}

extension SearchModel.Scope {
    var title: LocalizedStringKey {
        switch self {
        case .all: "All"
        case .shows: "Shows"
        case .episodes: "Episodes"
        case .moments: "Moments"
        }
    }
}

/// A section's name, with a way to the rest of what it lists.
private struct SearchSectionHeader: View {
    @Environment(AppModel.self) private var model
    let title: LocalizedStringKey
    var seeAll: SearchModel.Scope?

    var body: some View {
        HStack {
            Text(title)
            Spacer()
            if let seeAll {
                Button("See All") { model.search.scope = seeAll }
                    .buttonStyle(.themedLink)
            }
        }
    }
}

/// A followed show: artwork, name and author.
private struct FoundShowRow: View {
    let show: Show

    var body: some View {
        HStack(spacing: 12) {
            Artwork(address: show.imageURL, title: show.title, size: ArtworkSize.row)
            VStack(alignment: .leading, spacing: 2) {
                Text(show.title ?? show.feedURL).lineLimit(1)
                if let author = show.author {
                    Text(author)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        }
        .padding(.vertical, 3)
    }
}

/// A bookmark or a place in a transcript, in one list.
enum Moment: Identifiable {
    case marked(Bookmark)
    case said(TranscriptMoment)

    var ref: EpisodeRef {
        switch self {
        case .marked(let bookmark): bookmark.ref
        case .said(let moment): moment.ref
        }
    }

    var id: String {
        switch self {
        case .marked(let bookmark): "bookmark|\(bookmark.bookmarkID)"
        case .said(let moment): "transcript|\(moment.ref)"
        }
    }

    /// "Bookmark at 12:34", "Transcript at 1:01 · 2 places".
    var place: String {
        switch self {
        case .marked(let bookmark):
            "Bookmark at \(BookmarkedEpisode.moment(bookmark.positionSec))"
        case .said(let moment):
            (moment.paragraph.startMs.map { "Transcript at \(BookmarkedEpisode.moment($0 / 1000))" } ?? "Transcript")
                + (moment.count > 1 ? " · \(moment.count) places" : "")
        }
    }

    var text: String {
        switch self {
        case .marked(let bookmark): bookmark.note ?? ""
        case .said(let moment): moment.paragraph.text
        }
    }
}

/// Which episode, where in it, and the words around what was searched for. A
/// bookmark plays from its moment, as in the list of bookmarks; a transcript
/// opens at the paragraph; the title leads to the episode's page.
private struct MomentRow: View {
    @Environment(AppModel.self) private var model
    let moment: Moment
    let episode: EpisodeSummary?
    let terms: SearchTerms

    var body: some View {
        switch moment {
        case .marked(let bookmark):
            Button {
                model.search.remember()
                model.play(bookmark.ref, from: Double(bookmark.positionSec))
            } label: {
                label.contentShape(.rect)
            }
            .buttonStyle(.plain)
            .help("Play from this moment")
            .contextMenu {
                Button("Open Episode", systemImage: "info.circle") { model.openEpisodePage(bookmark.ref) }
            }
        case .said(let said):
            NavigationLink(
                value: Route.transcript(showID: said.ref.showID, guid: said.ref.guid, paragraph: said.index)
            ) { label }
        }
    }

    private var label: some View {
        HStack(alignment: .top, spacing: 12) {
            Artwork(address: episode?.artworkURL, title: episode?.showTitle, size: ArtworkSize.row)
            VStack(alignment: .leading, spacing: 2) {
                EpisodeTitleLink(ref: moment.ref, title: episode?.title).lineLimit(1)
                Text(moment.place)
                    .font(.callout)
                    .foregroundStyle(.tint)
                    .monospacedDigit()
                Text(MomentSearch.excerpt(terms, of: moment.text))
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 3)
    }
}

/// The searches made last, under the empty search field.
struct RecentSearchSuggestions: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if model.search.text.isEmpty, !model.search.recent.isEmpty {
            Section("Recent Searches") {
                ForEach(model.search.recent, id: \.self) { text in
                    Label(text, systemImage: "clock").searchCompletion(text)
                }
            }
            Button("Clear Recent Searches") { model.search.forgetRecent() }
        }
    }
}
