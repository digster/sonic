import SonicLibrary
import SonicModel
import SwiftData
import SwiftUI

/// Finds episodes by key and keeps up with them: for lists that name episodes
/// rather than hold them (Up Next, Downloads, Saved, playlists) and for the
/// episode page.
///
/// The library's own copy comes first. An episode of a show that is not
/// followed is shown from the details a playlist, saved entry or bookmark keeps of it.
///
/// A list makes one lookup for all its rows and hands each row its summary:
/// six queries, whatever its length. Take `index` once per `body`.
struct EpisodeLookup: DynamicProperty {
    @Query private var episodes: [Episode]
    @Query private var shows: [Show]
    @Query private var progress: [ListeningProgress]
    @Query private var items: [PlaylistItem]
    @Query private var saved: [SavedEpisode]
    @Query private var bookmarks: [Bookmark]

    init(_ refs: [EpisodeRef]) {
        let guids = refs.map(\.guid)
        _episodes = Query(Episode.withGuids(guids))
        _progress = Query(ListeningProgress.withGuids(guids))
        _items = Query(PlaylistItem.withGuids(guids))
        _saved = Query(SavedEpisode.withGuids(guids))
        _bookmarks = Query(Bookmark.withGuids(guids))
    }

    var index: EpisodeIndex {
        EpisodeIndex(
            episodes: episodes, shows: shows, progress: progress, items: items, saved: saved, bookmarks: bookmarks)
    }
}

/// Looks up `refs` for `content`: a list learns its episodes from a query, and
/// the lookup's own queries are fixed when a view is made, so it needs a view
/// inside the one that found them.
struct WithEpisodes<Content: View>: View {
    private var lookup: EpisodeLookup
    private let content: (EpisodeIndex) -> Content

    init(_ refs: [EpisodeRef], @ViewBuilder content: @escaping (EpisodeIndex) -> Content) {
        lookup = EpisodeLookup(refs)
        self.content = content
    }

    var body: some View { content(lookup.index) }
}

/// An episode's row in a list that names it by key: the row and a play button.
/// `play` replaces what the button starts (a playlist plays on from the row).
struct KeyedEpisodeRow: View {
    let ref: EpisodeRef
    /// Nil when nothing knows the episode any more.
    let episode: EpisodeSummary?
    /// Marks the episode as one of Saved's, where that is worth knowing.
    var isSaved = false
    /// Adds a button for the episode's page, in a list where clicking the row does not open it.
    var opensPage = false
    /// Something the list knows about the episode, before the buttons (when it was heard, say).
    var note: String?
    var play: (() -> Void)?

    var body: some View {
        // One container, whatever is in it: with the `if` at the top, a `List`
        // cannot tell how many rows this is, and builds every one to count them.
        HStack(spacing: 8) {
            if let episode {
                EpisodeRow(episode: episode, showsArtwork: true)
                Spacer(minLength: 8)
                if let note {
                    Text(note)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                        .lineLimit(1)
                }
                if isSaved {
                    Image(systemName: "bookmark.fill")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                        .help("Saved")
                        .accessibilityLabel("Saved")
                }
                if opensPage { OpenEpisodeButton(ref: ref) }
                PlayButton(ref: ref, play: play)
                    .disabled(!episode.hasAudio)
            } else {
                UnknownEpisodeLabel()
            }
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
