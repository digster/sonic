import SonicLibrary
import SonicModel
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

/// The fixed places in the sidebar, as the plan's Mac window draws them: the
/// phone's tabs become sidebar items, and followed shows are listed below them.
enum SidebarItem: String, CaseIterable, Identifiable {
    case home
    case upNext
    case saved
    case bookmarks
    case downloads
    case history

    var id: Self { self }

    var title: LocalizedStringKey {
        switch self {
        case .home: "Home"
        case .upNext: "Up Next"
        case .saved: "Saved"
        case .bookmarks: "Bookmarks"
        case .downloads: "Downloads"
        case .history: "History"
        }
    }

    var systemImage: String {
        switch self {
        case .home: "house"
        case .upNext: "text.line.first.and.arrowtriangle.forward"
        case .saved: "bookmark"
        // Not a bookmark: that shape says Saved.
        case .bookmarks: "pin"
        case .downloads: "arrow.down.circle"
        case .history: "clock.arrow.circlepath"
        }
    }
}

/// One window holding the library, the episodes and the player: the sidebar,
/// a detail pane that pages can be pushed onto, and the player bar floating over
/// the end of that pane. The toolbar's search field (⌘F) puts its results in the
/// detail pane while it holds anything.
struct RootView: View {
    @Environment(AppModel.self) private var model
    @FocusState private var isSearchFocused: Bool
    /// Where the pages and the player bar are. Never read in `body`, which would then run, with
    /// the sidebar and the page, for every step of a resize.
    @State private var layout = WindowLayout()

    var body: some View {
        let _ = BodyRuns.count(Self.self)
        @Bindable var model = model
        @Bindable var search = model.search
        NavigationSplitView {
            Sidebar()
                // Wide enough for the longest names, for those who drag it there.
                .navigationSplitViewColumnWidth(min: 200, ideal: 260, max: 480)
        } detail: {
            NavigationStack(path: $model.path) {
                detailRoot
                    .modifier(pageFrame)
                    .navigationDestination(for: Route.self) { route in
                        Group {
                            switch route {
                            case .show(let id): ShowView(showID: id)
                            case .episode(let showID, let guid): EpisodeView(showID: showID, guid: guid)
                            case .transcript(let showID, let guid, let paragraph):
                                TranscriptView(ref: EpisodeRef(showID: showID, guid: guid), found: paragraph)
                            case .recommended(let showID): RecommendedView(showID: showID)
                            case .preview(let request): ShowPreviewView(request: request)
                            }
                        }
                        .modifier(pageFrame)
                    }
            }
            // The sidebar stops here: a page's title needs room beside its picture.
            .navigationSplitViewColumnWidth(min: Self.narrowestPage, ideal: 800)
        }
        // Over the split view and not over the stack of pages, whose bar the next page would
        // cover: so there is one bar for all pages, which stays as it is when they change.
        .overlay(alignment: .bottomLeading) { FloatingPlayerBar(layout: layout) }
        .background { WindowBackdrop(appearance: model.appearance) }
        .searchable(text: $search.text, placement: .toolbar, prompt: Text("Shows, episodes, or a link"))
        .searchSuggestions { RecentSearchSuggestions() }
        .searchFocused($isSearchFocused)
        .onSubmit(of: .search) { model.search.submit() }
        // A search counts as made once one of its results is opened.
        .onChange(of: model.path) { if !model.path.isEmpty { model.search.remember() } }
        // Picking a place in the sidebar leaves search.
        .onChange(of: model.selection) { model.search.clear() }
        .onChange(of: model.searchFocusRequests) { isSearchFocused = true }
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button("Follow a Show", systemImage: "plus") { model.isFollowSheetShown = true }
                    .help("Follow a show by its feed address (⌘N)")
                RefreshButton()
                // With nothing in the player its bar is hidden, and an episode on a
                // speaker could not be taken over.
                if model.player.episode == nil { SpeakersButton() }
            }
        }
        .sheet(isPresented: $model.isFollowSheetShown) {
            FollowSheet()
        }
        .sheet(item: $model.playlistNameRequest) { request in
            PlaylistNameSheet(request: request)
        }
        .sheet(item: $model.showSettingsRequest) { request in
            ShowSettingsSheet(request: request)
        }
        .sheet(item: $model.folderRequest) { request in
            FolderSheet(request: request)
        }
        .sheet(item: $model.bookmarkRequest) { request in
            BookmarkSheet(request: request)
        }
        .sheet(item: $model.clipRequest) { request in
            ClipSheet(request: request, editor: model.clipEditor(for: request))
        }
        .fileImporter(
            isPresented: $model.isFilePickerShown,
            allowedContentTypes: model.fileImport == .opml ? Self.opmlTypes : [.json]
        ) { result in
            if case .success(let url) = result {
                Task { await model.importFile(from: url) }
            }
        }
        .alert(model.notice?.title ?? "", isPresented: $model.isNoticeShown, presenting: model.notice) { _ in
            Button("OK") {}
        } message: { notice in
            Text(notice.message)
        }
        .confirmationDialog(
            "Unfollow “\(model.pendingUnfollow?.title ?? "")”?", isPresented: $model.isUnfollowConfirmationShown,
            presenting: model.pendingUnfollow
        ) { pending in
            Button("Unfollow", role: .destructive) {
                Task { await model.unfollow(pending.showID) }
            }
        } message: { _ in
            Text(
                "Its episodes leave the library, except saved ones and those in playlists. What you have listened to is kept."
            )
        }
        .confirmationDialog(
            "Delete “\(model.pendingPlaylistDeletion?.name ?? "")”?", isPresented: $model.isPlaylistDeletionShown,
            presenting: model.pendingPlaylistDeletion
        ) { pending in
            Button("Delete", role: .destructive) {
                Task { await model.deletePlaylist(pending.id) }
            }
        } message: { _ in
            Text("The playlist goes; its episodes stay in your library.")
        }
        .confirmationDialog(
            "Remove the folder “\(model.pendingFolderRemoval ?? "")”?", isPresented: $model.isFolderRemovalShown,
            presenting: model.pendingFolderRemoval
        ) { name in
            Button("Remove Folder", role: .destructive) { model.removeFolder(name) }
        } message: { _ in
            Text("You still follow its shows; they go back to the main list.")
        }
        .modifier(SkipChapterAlert())
        .modifier(SubscriptionExporter())
        .task { await model.start() }
    }

    private var pageFrame: PageFrame {
        PageFrame(appearance: model.appearance, layout: layout)
    }

    @ViewBuilder private var detailRoot: some View {
        if model.search.isActive {
            SearchView()
        } else {
            placeRoot
        }
    }

    @ViewBuilder private var placeRoot: some View {
        switch model.selection {
        case .place(.home), nil:
            HomeView()
        case .place(.upNext):
            UpNextView()
        case .place(.downloads):
            DownloadsView()
        case .place(.saved):
            SavedView()
        case .place(.bookmarks):
            BookmarksView()
        case .place(.history):
            HistoryView()
        case .playlist(let id):
            PlaylistView(playlistID: id)
                .id(id)
        case .show(let id):
            ShowView(showID: id)
        }
    }

    static let narrowestPage: CGFloat = 460

    /// OPML files, or any XML.
    private static let opmlTypes: [UTType] = [TextFile.opml, .xml]
}

/// What the pages and the player bar floating over them have to know of each other. Both change
/// while the window is resized, so only the small views that place something by them read them
/// (`FloatingPlayerBar`, `PlayerBarRoom`): whatever reads them runs again for every step.
@MainActor
@Observable
private final class WindowLayout {
    /// Where the pages are in the window, beside the sidebar.
    var pane = Pane()
    /// How much of a page's end the player bar covers; 0 while there is none.
    var playerBarHeight: CGFloat = 0

    /// From where to where a page reaches across the window. Not how high it is: that hangs on
    /// the bar, which would then hang on itself.
    nonisolated struct Pane: Equatable {
        var x: CGFloat = 0
        var width: CGFloat = 0
    }
}

/// The player bar, over the pages and not over the sidebar.
private struct FloatingPlayerBar: View {
    let layout: WindowLayout

    var body: some View {
        // The stack is there without a bar in it too, and then says that it has no height.
        VStack(spacing: 0) { PlayerBar() }
            .frame(width: layout.pane.width)
            .onGeometryChange(for: CGFloat.self, of: \.size.height) { layout.playerBarHeight = $0 }
            .padding(.leading, layout.pane.x)
    }
}

/// The room that a page keeps for the player bar at its end.
private struct PlayerBarRoom: View {
    let layout: WindowLayout

    var body: some View {
        // Clear glass and not a clear colour alone, see `PageFrame`.
        Color.clear.frame(height: layout.playerBarHeight).glassEffect(.identity, in: .rect)
    }
}

/// What every page of the detail pane gets: the theme's colour, and room for the player bar at
/// its end. The page scrolls on under the bar's glass, and comes to rest above it. It has to be
/// told in the page itself: a safe area given to the split view around does not reach it.
/// In return the page says where it is, for the bar to be over it and not over the sidebar.
private struct PageFrame: ViewModifier {
    let appearance: Appearance
    let layout: WindowLayout

    func body(content: Content) -> some View {
        content
            // A bar and not an inset, so that what scrolls below the player fades out, as it does
            // under the toolbar. The system draws that for a bar with something in it, which clear
            // glass is and a clear colour is not.
            .safeAreaBar(edge: .bottom, spacing: 0) { PlayerBarRoom(layout: layout) }
            .themedPage(appearance)
            .onGeometryChange(for: WindowLayout.Pane.self) { page in
                let frame = page.frame(in: .global)
                return WindowLayout.Pane(x: frame.minX, width: frame.width)
            } action: {
                layout.pane = $0
            }
    }
}

/// The toolbar's Refresh button: checks every show; a spinner while a check runs.
struct RefreshButton: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if model.refresher.isRefreshing {
            ProgressView()
                .controlSize(.small)
                .help("Checking for new episodes…")
                .accessibilityLabel("Checking for new episodes")
        } else {
            Button("Refresh", systemImage: "arrow.clockwise") { model.refreshAll() }
                .help(helpText)
        }
    }

    private var helpText: String {
        guard let last = model.refresher.lastCheck else { return "Check for new episodes (⌘R)" }
        return "Check for new episodes (⌘R). Last checked \(last.formatted(.relative(presentation: .named)))."
    }
}

/// The sidebar: Home and the other places, the playlists, then every followed
/// show, sorted as chosen above them (`SidebarOrder`). Its search field (⌥⌘F)
/// narrows it to the playlists and shows that match, as Spotify's library does;
/// Return opens the first of them.
struct Sidebar: View {
    @Environment(AppModel.self) private var model
    @FocusState private var isSearchFocused: Bool
    @Query private var shows: [Show]
    @Query private var playlists: [Playlist]
    @Query private var recent: [Episode]
    @Query private var queue: [QueueEntry]
    @Query private var downloads: [Download]

    init() {
        _recent = Query(Episode.recent(since: HomeView.windowStart()))
    }

    var body: some View {
        let _ = BodyRuns.count(Self.self)
        @Bindable var model = model
        let terms = SearchTerms(model.librarySearch)
        @Bindable var order = model.sidebarOrder
        let sort = order.sort
        let lastHeard = order.lastHeard ?? LastHeard()
        let lastUpdated = order.lastUpdated ?? [:]
        let foundPlaylists = sort.playlists(playlists.filter { terms.matches($0.name) }, lastHeard)
        // A folder's name finds its shows; while searching they are listed without their folders.
        let foundShows = shows.filter { terms.matches($0.title ?? $0.feedURL, $0.author, $0.folder) }
        let listedShows =
            terms.isEmpty
            ? sort.shelved(foundShows, lastHeard, lastUpdated)
            : sort.shows(foundShows, lastHeard, lastUpdated).map(ShelfItem.show)
        List(selection: $model.selection) {
            if terms.isEmpty {
                Section {
                    ForEach(SidebarItem.allCases) { item in
                        Label(item.title, systemImage: item.systemImage)
                            .badge(badge(for: item))
                            .tag(SidebarSelection.place(item))
                    }
                }
            }
            // Not until it is known in which order: rows would trade places as soon as they are there.
            if order.isKnown {
                if terms.isEmpty, !(playlists.isEmpty && shows.isEmpty) {
                    HStack {
                        Spacer()
                        LibrarySortMenu(sort: $order.sort)
                    }
                    .selectionDisabled()
                }
                if terms.isEmpty || !foundPlaylists.isEmpty {
                    PlaylistsSection(playlists: foundPlaylists)
                }
                if terms.isEmpty || !foundShows.isEmpty {
                    showsSection(listedShows)
                }
            }
            if !terms.isEmpty {
                NewShowsSection(foundNothing: foundPlaylists.isEmpty && foundShows.isEmpty)
            }
        }
        .searchable(text: $model.librarySearch, placement: .sidebar, prompt: Text("Your library"))
        .searchFocused($isSearchFocused)
        .onSubmit(of: .search) {
            guard !terms.isEmpty else { return }
            if let playlist = foundPlaylists.first {
                model.selection = .playlist(playlist.playlistID)
            } else if let show = sort.shows(foundShows, lastHeard, lastUpdated).first {
                model.selection = .show(show.showID)
            } else {
                model.findNewShows()
            }
        }
        .onChange(of: model.librarySearchFocusRequests) { isSearchFocused = true }
        .onChange(of: model.player.isPlaying ? model.player.episode?.ref : nil, initial: true) { _, episode in
            order.playing(episode)
        }
    }

    /// The folders, each opening to its shows, among the shows that are in none.
    private func showsSection(_ found: [ShelfItem]) -> some View {
        Section("Shows") {
            if shows.isEmpty {
                Text("Shows you follow appear here.")
                    .foregroundStyle(.secondary)
                    .selectionDisabled()
            }
            ForEach(found) { item in
                switch item {
                case .folder(let folder): FolderSidebarGroup(folder: folder)
                case .show(let show): ShowSidebarRow(show: show)
                }
            }
        }
    }

    /// Home counts unplayed new episodes, Up Next its episodes, Downloads the
    /// finished ones; the others have no badge.
    private func badge(for item: SidebarItem) -> Int {
        switch item {
        case .home: recent.count { $0.state == .unplayed }
        case .upNext: queue.count
        case .downloads: downloads.count { $0.downloadState == .done }
        case .saved, .bookmarks, .history: 0
        }
    }
}

/// Under what a search of the sidebar found, or in its place: the same words,
/// looked for among shows that are not followed yet.
private struct NewShowsSection: View {
    @Environment(AppModel.self) private var model
    let foundNothing: Bool

    var body: some View {
        Section {
            if foundNothing {
                Text("Nothing in your library matches.")
                    .foregroundStyle(.secondary)
                    .selectionDisabled()
            }
            Button("Find New Shows", systemImage: "magnifyingglass") { model.findNewShows() }
                .buttonStyle(.themedLink)
                .selectionDisabled()
                .help("Search the podcast directory for “\(model.librarySearch)”")
        }
    }
}

/// A show's actions, for its context menu and its page.
struct ShowActions: View {
    @Environment(AppModel.self) private var model
    let show: Show

    var body: some View {
        Button("Check for New Episodes", systemImage: "arrow.clockwise") {
            let id = show.showID
            Task { await model.refresh(id) }
        }
        if let link = show.link.flatMap(URL.init(string:)), ShowNotes.isWebOrMail(show.link ?? "") {
            Link(destination: link) { Label("Open Website", systemImage: "safari") }
        }
        Button("Show Settings…", systemImage: "slider.horizontal.3") { model.askForSettings(of: show) }
        MoveToFolderMenu(show: show)
        Divider()
        Button("Unfollow…", systemImage: "minus.circle", role: .destructive) {
            model.askToUnfollow(show)
        }
    }
}

#Preview {
    RootView()
        .environment(AppModel.preview())
        .frame(width: 1000, height: 640)
}
