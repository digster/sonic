import SonicLibrary
import SonicModel
import SwiftData
import SwiftUI

/// Up Next (a sidebar place on the Mac): what plays after the current
/// episode, in order. Drag to reorder; remove from the context menu or with
/// the Delete key; Clear empties it after asking. Local to this Mac (D8).
struct UpNextView: View {
    @Environment(AppModel.self) private var model
    @Query(sort: \QueueEntry.position) private var entries: [QueueEntry]
    @State private var selection: Set<String> = []
    @State private var isClearConfirmationShown = false

    var body: some View {
        List(selection: $selection) {
            if let playing = model.player.episode {
                Section("Now playing") {
                    QueuedEpisodeRow(ref: playing.ref, isCurrent: true)
                        .selectionDisabled()
                }
            }
            Section("Up Next") {
                ForEach(entries, id: \.rowID) { entry in
                    QueuedEpisodeRow(ref: entry.ref, isCurrent: false)
                        .contextMenu {
                            Button("Play Now", systemImage: "play") { model.play(entry.ref) }
                            Button("Remove from Up Next", systemImage: "minus.circle") {
                                model.removeFromUpNext(entry.ref)
                            }
                        }
                }
                .onMove { model.moveInUpNext(fromOffsets: $0, toOffset: $1) }
                .onDelete { offsets in
                    for ref in offsets.map({ entries[$0].ref }) { model.removeFromUpNext(ref) }
                }
            }
        }
        .onDeleteCommand {
            for entry in entries where selection.contains(entry.rowID) { model.removeFromUpNext(entry.ref) }
            selection = []
        }
        .overlay {
            if entries.isEmpty && model.player.episode == nil {
                ContentUnavailableView {
                    Label("Nothing up next", systemImage: SidebarItem.upNext.systemImage)
                } description: {
                    Text("Choose Play Next or Play Last from any episode's menu to line it up here.")
                }
            }
        }
        .navigationTitle("Up Next")
        .toolbar {
            ToolbarItem {
                Button("Clear Up Next", systemImage: "trash") { isClearConfirmationShown = true }
                    .disabled(entries.isEmpty)
                    .help("Clear Up Next")
            }
        }
        .confirmationDialog("Clear Up Next?", isPresented: $isClearConfirmationShown) {
            Button("Clear", role: .destructive) { model.clearUpNext() }
        } message: {
            Text("Every episode leaves Up Next. Nothing else changes.")
        }
    }
}

extension QueueEntry {
    /// The row's id in Up Next: the episode's key.
    var rowID: String { "\(showID)|\(episodeGuid)" }
}

/// An episode of Up Next, found by its key: it may have left the library.
private struct QueuedEpisodeRow: View {
    @Query private var matches: [Episode]
    let ref: EpisodeRef
    let isCurrent: Bool

    init(ref: EpisodeRef, isCurrent: Bool) {
        self.ref = ref
        self.isCurrent = isCurrent
        _matches = Query(Episode.withKey(showID: ref.showID, guid: ref.guid))
    }

    var body: some View {
        HStack {
            if let episode = matches.first {
                EpisodeRow(episode: episode, showsArtwork: true)
                Spacer(minLength: 8)
                PlayButton(ref: ref)
            } else {
                Label("An episode no longer in your library", systemImage: "questionmark.circle")
                    .foregroundStyle(.secondary)
                Spacer()
            }
        }
        .listRowBackground(isCurrent ? Color.accentColor.opacity(0.08) : nil)
    }
}
