import SonicLibrary
import SonicModel
import SwiftData
import SwiftUI

/// Saved (a sidebar place): episodes kept to come back to, most recently saved
/// first. A row opens the episode's page. Saved episodes outlive unfollowing
/// their show, and are a file Drive sync carries (saved.json).
struct SavedView: View {
    @Environment(AppModel.self) private var model
    @Query(SavedEpisode.all()) private var saved: [SavedEpisode]

    var body: some View {
        let refs = saved.map(\.ref)
        WithEpisodes(refs) { episodes in
            List {
                ForEach(refs, id: \.self) { ref in
                    let episode = episodes.summary(ref)
                    NavigationLink(value: Route.episode(showID: ref.showID, guid: ref.guid)) {
                        KeyedEpisodeRow(ref: ref, episode: episode)
                    }
                    .contextMenu {
                        if let episode { EpisodeMenu(episode: episode) }
                    }
                    .swipeActions {
                        Button("Remove", systemImage: "bookmark.slash", role: .destructive) {
                            model.setSaved(ref, false)
                        }
                    }
                }
            }
        }
        .overlay {
            if saved.isEmpty {
                ContentUnavailableView {
                    Label("Nothing saved yet", systemImage: SidebarItem.saved.systemImage)
                } description: {
                    Text("Choose Save from any episode's menu, or on its page, to keep it here.")
                }
            }
        }
        .navigationTitle("Saved")
    }
}

/// Save or Remove from Saved, as the episode stands: for menus.
struct SaveMenuItem: View {
    @Environment(AppModel.self) private var model
    @Query private var saved: [SavedEpisode]
    let ref: EpisodeRef

    init(ref: EpisodeRef) {
        self.ref = ref
        _saved = Query(SavedEpisode.withKey(ref))
    }

    var body: some View {
        if saved.isEmpty {
            Button("Save", systemImage: "bookmark") { model.setSaved(ref, true) }
        } else {
            Button("Remove from Saved", systemImage: "bookmark.slash") { model.setSaved(ref, false) }
        }
    }
}
