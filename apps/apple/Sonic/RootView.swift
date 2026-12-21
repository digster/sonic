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
    case downloads

    var id: Self { self }

    var title: LocalizedStringKey {
        switch self {
        case .home: "Home"
        case .upNext: "Up Next"
        case .saved: "Saved"
        case .downloads: "Downloads"
        }
    }

    var systemImage: String {
        switch self {
        case .home: "house"
        case .upNext: "text.line.first.and.arrowtriangle.forward"
        case .saved: "bookmark"
        case .downloads: "arrow.down.circle"
        }
    }
}

/// One window holding the library, the episodes and the player: the sidebar,
/// a detail pane that pages can be pushed onto, and the player bar along the
/// bottom of both. The toolbar's search field (⌘F) puts its results in the
/// detail pane while it holds anything.
struct RootView: View {
    @Environment(AppModel.self) private var model
    @FocusState private var isSearchFocused: Bool

    var body: some View {
        @Bindable var model = model
        @Bindable var search = model.search
        NavigationSplitView {
            Sidebar()
                .navigationSplitViewColumnWidth(min: 200, ideal: 230, max: 320)
        } detail: {
            NavigationStack(path: $model.path) {
                detailRoot
                    .navigationDestination(for: Route.self) { route in
                        switch route {
                        case .show(let id): ShowView(showID: id)
                        case .episode(let showID, let guid): EpisodeView(showID: showID, guid: guid)
                        case .preview(let request): ShowPreviewView(request: request)
                        }
                    }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { PlayerBar() }
        .searchable(text: $search.text, placement: .toolbar, prompt: Text("Shows, or a link"))
        .searchFocused($isSearchFocused)
        .onSubmit(of: .search) { model.search.submit() }
        // Starting or ending a search shows its own root, not a page pushed before.
        .onChange(of: model.search.isActive) { model.path = [] }
        // Picking a place in the sidebar leaves search.
        .onChange(of: model.selection) { model.search.clear() }
        .onChange(of: model.searchFocusRequests) { isSearchFocused = true }
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button("Follow a Show", systemImage: "plus") { model.isFollowSheetShown = true }
                    .help("Follow a show by its feed address (⌘N)")
                RefreshButton()
            }
        }
        .sheet(isPresented: $model.isFollowSheetShown) {
            FollowSheet()
        }
        .sheet(item: $model.playlistNameRequest) { request in
            PlaylistNameSheet(request: request)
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
        .task { await model.start() }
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
        case .playlist(let id):
            PlaylistView(playlistID: id)
                .id(id)
        case .show(let id):
            ShowView(showID: id)
        }
    }

    /// OPML files: `.opml` (no system type exists for it), or any XML.
    private static let opmlTypes: [UTType] = [UTType(filenameExtension: "opml", conformingTo: .xml), .xml]
        .compactMap(\.self)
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

/// The sidebar: Home and the other places, the playlists, then every followed show.
struct Sidebar: View {
    @Environment(AppModel.self) private var model
    @Query private var shows: [Show]
    @Query private var recent: [Episode]
    @Query private var queue: [QueueEntry]
    @Query private var downloads: [Download]

    init() {
        _recent = Query(Episode.recent(since: HomeView.windowStart()))
    }

    var body: some View {
        @Bindable var model = model
        List(selection: $model.selection) {
            Section {
                ForEach(SidebarItem.allCases) { item in
                    Label(item.title, systemImage: item.systemImage)
                        .badge(badge(for: item))
                        .tag(SidebarSelection.place(item))
                }
            }
            PlaylistsSection()
            Section("Shows") {
                if shows.isEmpty {
                    Text("Shows you follow appear here.")
                        .foregroundStyle(.secondary)
                        .selectionDisabled()
                }
                ForEach(sortedShows) { show in
                    Label {
                        Text(show.title ?? show.feedURL)
                            .lineLimit(1)
                    } icon: {
                        Artwork(address: show.imageURL, title: show.title, size: 18)
                    }
                    .tag(SidebarSelection.show(show.showID))
                    .contextMenu {
                        ShowActions(show: show)
                    }
                }
            }
        }
    }

    /// Home counts unplayed new episodes, Up Next its episodes, Downloads the
    /// finished ones; Saved has no badge.
    private func badge(for item: SidebarItem) -> Int {
        switch item {
        case .home: recent.count { $0.state == .unplayed }
        case .upNext: queue.count
        case .downloads: downloads.count { $0.downloadState == .done }
        case .saved: 0
        }
    }

    /// Shows by title as people read them ("the Slow Lathe" between R and T).
    private var sortedShows: [Show] {
        shows.sorted { ($0.title ?? $0.feedURL).localizedStandardCompare($1.title ?? $1.feedURL) == .orderedAscending }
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
