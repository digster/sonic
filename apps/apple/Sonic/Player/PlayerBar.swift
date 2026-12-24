import SonicLibrary
import SonicModel
import SonicPlayback
import SwiftUI

/// The player along the bottom of the window, on every screen (plan, "The
/// player bar stays in view on every screen"): the episode, the transport,
/// the scrubber, its chapters, speed and sleep timer, and the volume. A click on the
/// episode opens its page. Hidden while the player is empty.
struct PlayerBar: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if let episode = model.player.episode {
            HStack(spacing: 16) {
                Button {
                    model.openEpisodePage(episode.ref)
                } label: {
                    HStack(spacing: 10) {
                        Artwork(address: episode.artworkURL, title: episode.showTitle, size: 36)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(episode.title ?? "Untitled episode")
                                .font(.callout.weight(.semibold))
                                .lineLimit(1)
                            HStack(spacing: 6) {
                                Text(episode.showTitle ?? "")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                // The show gives way, as the place is what is new here.
                                SpeakerName(outputs: model.outputs)
                                    .layoutPriority(1)
                            }
                        }
                    }
                    .frame(width: 220, alignment: .leading)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .help("Open the episode's page")

                TransportButtons()

                if let problem = model.player.problem ?? model.outputs.problem {
                    Label(problem, systemImage: "exclamationmark.triangle")
                        .font(.callout)
                        .foregroundStyle(.orange)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    Scrubber()
                        .frame(maxWidth: .infinity)
                }

                HStack(spacing: 12) {
                    TranscriptButton(ref: episode.ref, iconOnly: true)
                    BookmarkButton()
                    ShareMenu()
                    ChaptersMenu()
                    SpeedMenu()
                    SpeakersButton()
                        .buttonStyle(.borderless)
                    SleepMenu()
                    VolumeControl()
                        .frame(width: 96)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background(.bar)
            .overlay(alignment: .top) { Divider() }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Player")
            // Why a speaker let go is said until the episode plays on.
            .onChange(of: model.player.isPlaying) { _, isPlaying in
                if isPlaying { model.outputs.dismissProblem() }
            }
        }
    }
}
