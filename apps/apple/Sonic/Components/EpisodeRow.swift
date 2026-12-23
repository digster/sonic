import SonicLibrary
import SwiftUI

/// An episode's state as the plan draws it everywhere an episode is listed: a
/// dot for unplayed, a bar for in progress, a tick for played.
struct EpisodeStateMark: View {
    let state: EpisodeState

    var body: some View {
        Group {
            switch state {
            case .unplayed:
                Circle()
                    .fill(.tint)
                    .frame(width: 7, height: 7)
            case .inProgress:
                ZStack(alignment: .leading) {
                    Capsule().fill(.quaternary)
                    Capsule().fill(.tint).frame(width: max(4, 24 * state.fraction))
                }
                .frame(width: 24, height: 4)
            case .played:
                Image(systemName: "checkmark")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement()
        .accessibilityLabel(label)
    }

    private var label: Text {
        switch state {
        case .unplayed: Text("Unplayed")
        case .inProgress: Text("In progress")
        case .played: Text("Played")
        }
    }
}

/// One episode in a list: its title, then its state with the date and length
/// (or the time left, once started). Lists that mix shows add the artwork.
struct EpisodeRow: View {
    @Environment(\.compactLists) private var isCompact
    let episode: EpisodeSummary
    var showsArtwork = false

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            if showsArtwork {
                Artwork(address: episode.artworkURL, title: episode.showTitle, size: isCompact ? 28 : 40)
            }
            VStack(alignment: .leading, spacing: isCompact ? 0 : 3) {
                Text(episode.title ?? "Untitled episode")
                    .lineLimit(isCompact ? 1 : 2)
                    .foregroundStyle(episode.state == .played ? .secondary : .primary)
                HStack(spacing: 6) {
                    EpisodeStateMark(state: episode.state)
                    Text(details)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        }
        .padding(.vertical, isCompact ? 0 : 3)
        .accessibilityElement(children: .combine)
    }

    /// "Copper Hour · 18 Dec · 52 min", the show only where shows are mixed.
    private var details: String {
        let state = episode.state
        let length: String? =
            if case .inProgress(let position, let duration) = state {
                Formatting.remaining(positionSec: position, durationSec: duration)
            } else {
                Formatting.duration(episode.durationSec)
            }
        let show = showsArtwork ? episode.showTitle : nil
        // Known only by name (a playlist file may give no more): the feed has the audio.
        let hint = episode.hasAudio || episode.isFollowed ? nil : "Follow the show to play this"
        return [show, Formatting.date(episode.publishedAt), length, hint].compactMap(\.self)
            .joined(separator: " · ")
    }
}

/// An episode of the library in a list: the row, a play button at its end,
/// and the episode's actions on a right click.
struct EpisodeListRow: View {
    let episode: Episode
    var showsArtwork = false

    var body: some View {
        let summary = EpisodeSummary(episode)
        HStack(spacing: 8) {
            EpisodeRow(episode: summary, showsArtwork: showsArtwork)
            Spacer(minLength: 8)
            PlayButton(ref: summary.ref)
        }
        .contextMenu {
            EpisodeMenu(episode: summary)
        }
    }
}
