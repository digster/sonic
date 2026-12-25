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
/// (or the time left, once started). Lists that mix shows add the artwork and the
/// show's name. The title and the name lead to their pages.
struct EpisodeRow: View {
    @Environment(AppModel.self) private var model
    @Environment(\.compactLists) private var isCompact
    let episode: EpisodeSummary
    var showsArtwork = false

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            if showsArtwork {
                Artwork(
                    address: episode.artworkURL, title: episode.showTitle,
                    size: isCompact ? ArtworkSize.compactRow : ArtworkSize.row)
            }
            VStack(alignment: .leading, spacing: isCompact ? 0 : 3) {
                EpisodeTitleLink(
                    ref: episode.ref, title: episode.title, rest: episode.state == .played ? .secondary : .primary
                )
                .lineLimit(isCompact ? 1 : 2)
                HStack(spacing: 6) {
                    EpisodeStateMark(state: episode.state)
                    HStack(spacing: 0) {
                        let show = showsArtwork ? episode.showTitle : nil
                        if let show { ShowNameLink(name: show, route: episode.showRoute) }
                        if !details.isEmpty {
                            Text(show == nil ? details : " · " + details)
                                .foregroundStyle(.secondary)
                                // A long name gives way: the date and the length are the row's own.
                                .layoutPriority(1)
                        }
                    }
                    .font(.callout)
                    .lineLimit(1)
                }
            }
        }
        .padding(.vertical, isCompact ? 0 : 3)
        // One element to VoiceOver, which finds where the links lead among its actions.
        .accessibilityElement(children: .combine)
        .accessibilityActions {
            Button("Open Episode") {
                model.open(.episode(showID: episode.ref.showID, guid: episode.ref.guid))
            }
            if showsArtwork, let route = episode.showRoute { Button("Go to Show") { model.open(route) } }
        }
    }

    /// "18 Dec · 52 min".
    private var details: String {
        let state = episode.state
        let length: String? =
            if case .inProgress(let position, let duration) = state {
                Formatting.remaining(positionSec: position, durationSec: duration)
            } else {
                Formatting.duration(episode.durationSec)
            }
        // Known only by name (a playlist file may give no more): the feed has the audio.
        let hint = episode.hasAudio || episode.isFollowed ? nil : "Follow the show to play this"
        return [Formatting.date(episode.publishedAt), length, hint].compactMap(\.self)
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
