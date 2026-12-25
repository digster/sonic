import AppKit
import SonicLibrary
import SonicModel
import SonicPlayback
import SwiftData
import SwiftUI

/// The menu-bar player (plan: "Menu-bar mini player"): playback without
/// opening the window, with the same scrubber and controls as the bar, the
/// next episode in Up Next, and a way back to the window.
struct MiniPlayer: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow
    @Query(sort: \QueueEntry.position) private var queue: [QueueEntry]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let episode = model.player.episode {
                HStack(spacing: 10) {
                    Artwork(address: episode.artworkURL, title: episode.showTitle, size: ArtworkSize.miniPlayer)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(episode.title ?? "Untitled episode")
                            .font(.callout.weight(.semibold))
                            .lineLimit(2)
                        Text(episode.showTitle ?? "")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        SpeakerName(outputs: model.outputs)
                    }
                }
                if let problem = model.player.problem {
                    Label(problem, systemImage: "exclamationmark.triangle")
                        .font(.caption)
                        .foregroundStyle(.orange)
                } else {
                    Scrubber()
                }
                HStack {
                    TransportButtons(large: true)
                    Spacer()
                    ChaptersMenu()
                    SpeedMenu()
                    SleepMenu()
                }
                VolumeControl()
            } else {
                Label("Nothing playing", systemImage: "headphones")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 8)
            }
            if let next = queue.first {
                Divider()
                UpNextPeek(ref: next.ref, more: queue.count - 1)
            }
            Divider()
            HStack {
                Button("Open Sonic") {
                    openWindow(id: SonicApp.libraryWindow)
                    NSApp.activate()
                }
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }
            }
            .buttonStyle(.borderless)
        }
        .padding(14)
        .frame(width: 320)
    }
}

/// "Up Next: <episode>", with a button that plays it now.
private struct UpNextPeek: View {
    @Environment(AppModel.self) private var model
    @Query private var matches: [Episode]
    let ref: EpisodeRef
    let more: Int

    init(ref: EpisodeRef, more: Int) {
        self.ref = ref
        self.more = more
        _matches = Query(Episode.withKey(showID: ref.showID, guid: ref.guid))
    }

    var body: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text(more > 0 ? "Up Next, then \(more) more" : "Up Next")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(matches.first?.title ?? "An episode no longer in your library")
                    .font(.callout)
                    .lineLimit(1)
            }
            Spacer()
            Button("Play Now", systemImage: "play.circle") {
                Task { await model.player.playNextInUpNext() }
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
            .font(.title3)
            .help("Play it now")
        }
    }
}

/// The menu bar's icon: headphones, or a waveform while something plays.
struct MenuBarIcon: View {
    let player: Player

    var body: some View {
        Image(systemName: player.isPlaying ? "waveform" : "headphones")
            .accessibilityLabel("Sonic")
    }
}
