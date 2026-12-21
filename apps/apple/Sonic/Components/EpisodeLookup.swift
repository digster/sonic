import SonicLibrary
import SonicModel
import SwiftData
import SwiftUI

/// Finds an episode by its key and keeps up with it: for lists that name
/// episodes rather than hold them (Up Next, Downloads, Saved, playlists) and
/// for the episode page.
///
/// The library's own copy comes first. An episode of a show that is not
/// followed is shown from the details a playlist or saved entry keeps of it.
/// Every query is one row by an indexed key.
struct EpisodeLookup: DynamicProperty {
    let ref: EpisodeRef
    @Query private var episodes: [Episode]
    @Query private var shows: [Show]
    @Query private var progress: [ListeningProgress]
    @Query private var items: [PlaylistItem]
    @Query private var saved: [SavedEpisode]

    init(_ ref: EpisodeRef) {
        self.ref = ref
        _episodes = Query(Episode.withKey(showID: ref.showID, guid: ref.guid))
        _shows = Query(Show.withID(ref.showID))
        _progress = Query(ListeningProgress.withKey(ref))
        _items = Query(PlaylistItem.ofEpisode(ref))
        _saved = Query(SavedEpisode.withKey(ref))
    }

    /// The library's episode; nil when its show is not followed, or the episode
    /// left the feed before the show was.
    var episode: Episode? { episodes.first }

    var isSaved: Bool { !saved.isEmpty }

    /// What to show of it; nil when nothing knows the episode any more.
    var summary: EpisodeSummary? {
        EpisodeSummary(
            ref: ref, episode: episode, show: shows.first, progress: progress.first,
            // Playlists first, as the player looks (`LibraryStore.cachedDetails`).
            cached: EpisodeCache.best(of: items.map(\.cache) + saved.map(\.cache)))
    }
}

/// An episode's row in a list that names it by key: the row, a play button, and
/// the episode's actions on a right click. `play` replaces what the button
/// starts (a playlist plays on from the row).
struct KeyedEpisodeRow: View {
    private var lookup: EpisodeLookup
    private let showsMenu: Bool
    private let play: (() -> Void)?

    init(ref: EpisodeRef, showsMenu: Bool = true, play: (() -> Void)? = nil) {
        lookup = EpisodeLookup(ref)
        self.showsMenu = showsMenu
        self.play = play
    }

    var body: some View {
        if let summary = lookup.summary {
            let row = HStack(spacing: 8) {
                EpisodeRow(episode: summary, showsArtwork: true)
                Spacer(minLength: 8)
                PlayButton(ref: summary.ref, play: play)
                    .disabled(!summary.hasAudio)
            }
            if showsMenu {
                row.contextMenu { EpisodeMenu(episode: summary) }
            } else {
                row
            }
        } else {
            UnknownEpisodeLabel()
        }
    }
}

/// Stands in for an episode nothing knows any more: its show was unfollowed,
/// and no playlist or saved entry keeps its details.
struct UnknownEpisodeLabel: View {
    var body: some View {
        Label("An episode no longer in your library", systemImage: "questionmark.circle")
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}
