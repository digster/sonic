import SonicLibrary
import SonicModel
import SonicPlayback
import SwiftUI

/// The player, a bar of Liquid Glass floating over the end of the page, on every screen (plan,
/// "The player bar stays in view on every screen"): the episode, the transport, the scrubber,
/// its chapters, speed and sleep timer, and the volume. A click on the picture or the title
/// opens the episode's page, and one on the show's name the show's. Hidden while the player is
/// empty.
struct PlayerBar: View {
    @Environment(AppModel.self) private var model

    /// Between the bar and the edges of the page.
    static let margin: CGFloat = 10
    /// Between its edge and what is in it.
    private static let padding: CGFloat = 10
    /// Around the same centre as the corners of the picture inside.
    private static let cornerRadius = Artwork.cornerRadius(for: ArtworkSize.playerBar) + padding

    var body: some View {
        if let episode = model.player.episode {
            // One row where the page is wide enough, else two.
            ViewThatFits(in: .horizontal) {
                wide(episode)
                narrow(episode)
            }
            .padding(.leading, Self.padding)
            .padding(.trailing, 16)
            .padding(.vertical, Self.padding)
            // The page's own colours shine through, so a theme needs no colour here.
            .glassEffect(.regular, in: .rect(cornerRadius: Self.cornerRadius))
            .padding(.horizontal, Self.margin)
            .padding(.bottom, Self.margin)
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Player")
            // Why a speaker let go is said until the episode plays on.
            .onChange(of: model.player.isPlaying) { _, isPlaying in
                if isPlaying { model.outputs.dismissProblem() }
            }
        }
    }

    /// It is taken while its narrowest fits, which is what the ideal widths say.
    private func wide(_ episode: PlayableEpisode) -> some View {
        HStack(spacing: 16) {
            NowPlayingTitle(episode: episode)
                // The title gives way before the scrubber does.
                .frame(minWidth: 150, idealWidth: 150, maxWidth: 250, alignment: .leading)
            TransportButtons()
            place
                .frame(minWidth: 130, idealWidth: 130, maxWidth: .infinity)
            HStack(spacing: 12) {
                PlayerBarButtons(ref: episode.ref)
                VolumeControl()
                    .frame(width: 96)
            }
        }
    }

    /// The volume has its keys (⌘↑, ⌘↓) and the Controls menu when there is no room for its slider.
    private func narrow(_ episode: PlayableEpisode) -> some View {
        VStack(spacing: 6) {
            HStack(spacing: 16) {
                NowPlayingTitle(episode: episode)
                    .frame(maxWidth: .infinity, alignment: .leading)
                TransportButtons()
            }
            HStack(spacing: 16) {
                place
                    .frame(minWidth: 100, maxWidth: .infinity)
                HStack(spacing: 10) { PlayerBarButtons(ref: episode.ref) }
            }
        }
    }

    /// The place in the episode, or why it does not play.
    @ViewBuilder private var place: some View {
        if let problem = model.player.problem ?? model.outputs.problem {
            Label(problem, systemImage: "exclamationmark.triangle")
                .font(.callout)
                .foregroundStyle(.orange)
                .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            Scrubber()
        }
    }
}

/// The episode in the player: its picture, its title and its show, each leading to its page.
private struct NowPlayingTitle: View {
    @Environment(AppModel.self) private var model
    let episode: PlayableEpisode

    var body: some View {
        HStack(spacing: 10) {
            Button {
                model.openEpisodePage(episode.ref)
            } label: {
                Artwork(address: episode.artworkURL, title: episode.showTitle, size: ArtworkSize.playerBar)
            }
            .buttonStyle(.plain)
            .help("Open the episode's page")
            // The title beside it says and does the same.
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                EpisodeTitleLink(ref: episode.ref, title: episode.title, leavesSearch: true)
                    .font(.callout.weight(.semibold))
                    .lineLimit(1)
                HStack(spacing: 6) {
                    if let show = episode.showTitle {
                        WithEpisodes([episode.ref]) { index in
                            ShowNameLink(name: show, route: index.summary(episode.ref)?.showRoute, leavesSearch: true)
                        }
                        .font(.caption)
                        .lineLimit(1)
                    }
                    // The show gives way, as the place is what is new here.
                    SpeakerName(outputs: model.outputs)
                        .layoutPriority(1)
                }
            }
        }
    }
}

/// What else can be done with the episode, and how it plays.
private struct PlayerBarButtons: View {
    let ref: EpisodeRef

    var body: some View {
        TranscriptButton(ref: ref, iconOnly: true)
        BookmarkButton()
        ShareMenu()
        ChaptersMenu()
        SpeedMenu()
        SpeakersButton()
            .buttonStyle(.borderless)
        SleepMenu()
    }
}
