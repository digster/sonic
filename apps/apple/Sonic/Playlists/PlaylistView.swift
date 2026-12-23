import SonicLibrary
import SonicModel
import SwiftData
import SwiftUI

/// A playlist's page: its episodes in play order. Play All, a row's play
/// button, a double click or Return plays from there to the end; a row's info
/// button opens the episode. Drag to reorder; remove from the context menu or
/// with the Delete key. Save All keeps the episodes in Saved, or only the
/// selected ones while there is a selection. The field in the header narrows the
/// list by title and show; the order cannot be changed while it does.
struct PlaylistView: View {
    @Environment(AppModel.self) private var model
    @Query private var matches: [Playlist]
    @Query private var items: [PlaylistItem]
    @State private var selection: Set<EpisodeRef> = []
    @State private var search = ""
    private let playlistID: String

    init(playlistID: String) {
        self.playlistID = playlistID
        _matches = Query(Playlist.withID(playlistID))
        _items = Query(PlaylistItem.ofPlaylist(playlistID))
    }

    var body: some View {
        if let playlist = matches.first {
            let refs = items.map(\.ref)
            WithEpisodes(refs) { list(of: playlist, refs, $0) }
                .onDeleteCommand {
                    model.removeFromPlaylist(playlistID, Array(selection))
                    selection = []
                }
                .overlay {
                    if items.isEmpty {
                        ContentUnavailableView {
                            Label("No episodes yet", systemImage: "music.note.list")
                        } description: {
                            Text("Choose Add to Playlist from any episode's menu.")
                        }
                    }
                }
                .navigationTitle(playlist.name)
                .toolbar {
                    ToolbarItem {
                        Menu("Playlist Actions", systemImage: "ellipsis.circle") {
                            PlaylistActions(playlist: playlist)
                        }
                        .help("Playlist actions")
                    }
                }
        } else {
            ContentUnavailableView(
                "Playlist not found", systemImage: "music.note.list",
                description: Text("It is no longer in your library."))
        }
    }

    /// The episodes that the field leaves, in play order.
    private func list(of playlist: Playlist, _ refs: [EpisodeRef], _ episodes: EpisodeIndex) -> some View {
        let terms = SearchTerms(search)
        let shown = terms.isEmpty ? refs : refs.filter { episodes.matches($0, terms) }
        // Some of the rows do not tell where among all of them one was dropped.
        let reorder: ((IndexSet, Int) -> Void)? = terms.isEmpty ? { move(from: $0, to: $1) } : nil
        return List(selection: $selection) {
            Section {
                ForEach(shown, id: \.self) { ref in
                    KeyedEpisodeRow(
                        ref: ref, episode: episodes.summary(ref), isSaved: episodes.isSaved(ref), opensPage: true
                    ) {
                        model.playPlaylist(playlistID, from: ref)
                    }
                }
                .onMove(perform: reorder)
                .onDelete { offsets in
                    model.removeFromPlaylist(playlistID, offsets.map { shown[$0] })
                }
            } header: {
                header(playlist, toSave: selection.isEmpty ? refs : refs.filter(selection.contains), episodes)
            }
        }
        .overlay {
            if shown.isEmpty, !refs.isEmpty { ContentUnavailableView.search(text: search) }
        }
        .contextMenu(forSelectionType: EpisodeRef.self) { chosen in
            let chosen = refs.filter(chosen.contains)
            PlaylistItemsMenu(
                playlistID: playlistID, chosen: chosen, unsaved: chosen.filter { !episodes.isSaved($0) },
                episode: chosen.first.flatMap(episodes.summary))
        } primaryAction: { chosen in
            // Several rows: from the first of them.
            if let first = refs.first(where: chosen.contains) { model.playPlaylist(playlistID, from: first) }
        }
    }

    private func move(from offsets: IndexSet, to destination: Int) {
        model.reorderPlaylist(
            playlistID, as: QueueOrder.move(items.map(\.ref), fromOffsets: offsets, toOffset: destination))
    }

    /// The name, size and origin, the search field, Save All and Play All. A section header, so it
    /// stays put while the list scrolls and is not a row to select or drag over.
    /// `toSave` is what Save would keep: the whole playlist, or the selection.
    private func header(_ playlist: Playlist, toSave: [EpisodeRef], _ episodes: EpisodeIndex) -> some View {
        let unsaved = toSave.filter { !episodes.isSaved($0) }
        return HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text(playlist.name)
                    .font(.title.weight(.bold))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                Text(PlaylistText.summary(count: items.count, source: playlist.source))
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            if !items.isEmpty { PageSearchField(prompt: "Search Playlist", text: $search) }
            Button(
                PlaylistText.save(selected: selection.isEmpty ? 0 : toSave.count, unsaved: unsaved.count),
                systemImage: unsaved.isEmpty && !items.isEmpty ? "bookmark.fill" : "bookmark"
            ) {
                model.setSaved(unsaved, true)
            }
            .controlSize(.large)
            .disabled(unsaved.isEmpty)
            .help(
                selection.isEmpty
                    ? "Keep all of these episodes in Saved" : "Keep the selected episodes in Saved")
            Button("Play All", systemImage: "play.fill") { model.playPlaylist(playlistID) }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(items.isEmpty)
        }
        .textCase(nil)
        .padding(.vertical, 8)
    }
}

extension EpisodeIndex {
    /// Whether the episode's title and show have every word.
    fileprivate func matches(_ ref: EpisodeRef, _ terms: SearchTerms) -> Bool {
        summary(ref).map { terms.matches($0.title, $0.showTitle) } ?? false
    }
}

/// The context menu of a playlist's rows: one episode has all its actions,
/// several can be saved or removed together.
private struct PlaylistItemsMenu: View {
    @Environment(AppModel.self) private var model
    let playlistID: String
    /// The rows clicked, in play order; none on the empty part of the list.
    let chosen: [EpisodeRef]
    /// Those of them that are not in Saved.
    let unsaved: [EpisodeRef]
    /// The first of them.
    let episode: EpisodeSummary?

    var body: some View {
        if let ref = chosen.first {
            if chosen.count == 1 {
                Button("Open Episode", systemImage: "info.circle") { model.openEpisodePage(ref) }
                Divider()
                Button("Play from Here", systemImage: "play.square.stack") {
                    model.playPlaylist(playlistID, from: ref)
                }
                .disabled(episode?.hasAudio != true)
                if let episode { EpisodeMenu(episode: episode) }
            } else if unsaved.isEmpty {
                Button("Remove \(chosen.count) Episodes from Saved", systemImage: "bookmark.slash") {
                    model.setSaved(chosen, false)
                }
            } else {
                // Those already there stay where they are, so only the others count.
                Button("Save \(PlaylistText.count(unsaved.count))", systemImage: "bookmark") {
                    model.setSaved(unsaved, true)
                }
            }
            Divider()
            Button(
                chosen.count == 1 ? "Remove from Playlist" : "Remove \(chosen.count) Episodes from Playlist",
                systemImage: "minus.circle"
            ) {
                model.removeFromPlaylist(playlistID, chosen)
            }
        }
    }
}

/// A playlist's actions, for its page and its sidebar row.
struct PlaylistActions: View {
    @Environment(AppModel.self) private var model
    let playlist: Playlist

    var body: some View {
        Button("Play All", systemImage: "play") { model.playPlaylist(playlist.playlistID) }
        Button("Save All Episodes", systemImage: "bookmark") { model.savePlaylistEpisodes(playlist.playlistID) }
        Divider()
        Button("Rename…", systemImage: "pencil") { model.askToRename(playlist) }
        Button("Delete Playlist…", systemImage: "trash", role: .destructive) { model.askToDelete(playlist) }
    }
}

/// The sidebar's Playlists section: `playlists` (all of them by name, or those
/// a search found), each with its number of episodes, and a button in the
/// header for a new one.
struct PlaylistsSection: View {
    @Environment(AppModel.self) private var model
    let playlists: [Playlist]

    var body: some View {
        Section {
            if playlists.isEmpty {
                Text("Playlists you make appear here.")
                    .foregroundStyle(.secondary)
                    .selectionDisabled()
            }
            ForEach(playlists, id: \.playlistID) { playlist in
                PlaylistSidebarRow(playlist: playlist)
                    .tag(SidebarSelection.playlist(playlist.playlistID))
                    .contextMenu { PlaylistActions(playlist: playlist) }
            }
        } header: {
            HStack {
                Text("Playlists")
                Spacer()
                Button("New Playlist", systemImage: "plus") { model.askForNewPlaylist() }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .help("New playlist (⇧⌘N)")
                    // In line with the rows' badges, which the header sticks out past.
                    .padding(.trailing, 10)
            }
        }
    }
}

/// A playlist in the sidebar. It counts its own items, so a change to one
/// playlist redraws one row.
private struct PlaylistSidebarRow: View {
    let playlist: Playlist
    @Query private var items: [PlaylistItem]

    init(playlist: Playlist) {
        self.playlist = playlist
        _items = Query(PlaylistItem.ofPlaylist(playlist.playlistID))
    }

    var body: some View {
        Label(playlist.name, systemImage: "music.note.list")
            .lineLimit(1)
            .badge(items.count)
    }
}

/// Add to Playlist, for an episode's menu and its page: every playlist (a tick
/// and no action where it already is), then a new one to hold it.
struct AddToPlaylistMenu: View {
    @Environment(AppModel.self) private var model
    @Query private var playlists: [Playlist]
    @Query private var places: [PlaylistItem]
    let ref: EpisodeRef

    init(ref: EpisodeRef) {
        self.ref = ref
        _places = Query(PlaylistItem.ofEpisode(ref))
    }

    var body: some View {
        let holding = Set(places.map(\.playlistID))
        Menu("Add to Playlist", systemImage: "text.badge.plus") {
            ForEach(Playlist.byName(playlists), id: \.playlistID) { playlist in
                let id = playlist.playlistID
                if holding.contains(id) {
                    Button(playlist.name, systemImage: "checkmark") {}
                        .disabled(true)
                } else {
                    Button(playlist.name) { model.addToPlaylist(id, [ref]) }
                }
            }
            if !playlists.isEmpty { Divider() }
            Button("New Playlist…", systemImage: "plus") { model.askForNewPlaylist(adding: [ref]) }
        }
    }
}
