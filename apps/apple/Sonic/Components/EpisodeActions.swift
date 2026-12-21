import SonicLibrary
import SonicModel
import SwiftUI

/// A round play button for an episode row (the plan's mockups give every row
/// one): pause while that episode plays.
struct PlayButton: View {
    @Environment(AppModel.self) private var model
    let ref: EpisodeRef

    var body: some View {
        let playing = model.isPlaying(ref)
        Button(playing ? "Pause" : "Play", systemImage: playing ? "pause.circle.fill" : "play.circle.fill") {
            model.playOrPause(ref)
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.borderless)
        .font(.title2)
        .foregroundStyle(.tint)
        .help(playing ? "Pause" : "Play")
    }
}

/// An episode's actions, for its context menu: play, queue, mark.
struct EpisodeMenu: View {
    @Environment(AppModel.self) private var model
    let episode: Episode

    var body: some View {
        let ref = episode.ref
        if model.isPlaying(ref) {
            Button("Pause", systemImage: "pause") { model.player.pause() }
        } else {
            Button(episode.state.isStarted ? "Resume" : "Play", systemImage: "play") { model.play(ref) }
        }
        Button("Play Next", systemImage: "text.line.first.and.arrowtriangle.forward") { model.playNext(ref) }
        Button("Play Last", systemImage: "text.line.last.and.arrowtriangle.forward") { model.playLast(ref) }
        DownloadMenuItems(ref: ref)
        Divider()
        if episode.state == .played {
            Button("Mark as Unplayed", systemImage: "circle") { model.setPlayed(ref, false) }
        } else {
            Button("Mark as Played", systemImage: "checkmark.circle") { model.setPlayed(ref, true) }
        }
    }
}

extension Episode {
    /// The episode's key.
    var ref: EpisodeRef { EpisodeRef(showID: showID, guid: guid) }
}

extension EpisodeState {
    /// Started and not finished.
    var isStarted: Bool {
        if case .inProgress = self { true } else { false }
    }
}
