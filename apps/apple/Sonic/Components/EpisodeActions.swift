import SonicLibrary
import SonicModel
import SwiftUI

/// A round play button for an episode row (the plan's mockups give every row
/// one): pause while that episode plays.
struct PlayButton: View {
    @Environment(AppModel.self) private var model
    @Environment(\.isEnabled) private var isEnabled
    let ref: EpisodeRef
    /// What starting the episode does, when that is more than playing it alone.
    var play: (() -> Void)?

    var body: some View {
        let playing = model.isPlaying(ref)
        Button(playing ? "Pause" : "Play", systemImage: playing ? "pause.circle.fill" : "play.circle.fill") {
            if let play, model.player.episode?.ref != ref { play() } else { model.playOrPause(ref) }
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.borderless)
        .font(.title2)
        // A colour of its own does not dim when the button is disabled.
        .foregroundStyle(isEnabled ? AnyShapeStyle(.tint) : AnyShapeStyle(.quaternary))
        .help(playing ? "Pause" : "Play")
    }
}

/// Every action of an episode, for its context menu and its page's: play, queue, save, add
/// to a playlist, download, read, share, mark, summarize. What needs its audio is off when
/// no address is known for it.
struct EpisodeMenu: View {
    @Environment(AppModel.self) private var model
    let episode: EpisodeSummary
    /// On the episode's own page, which has buttons for playing, saving and downloading.
    var isOnPage = false

    var body: some View {
        let ref = episode.ref
        Group {
            if !isOnPage {
                if model.isPlaying(ref) {
                    Button("Pause", systemImage: "pause") { model.player.pause() }
                } else {
                    Button(episode.state.isStarted ? "Resume" : "Play", systemImage: "play") { model.play(ref) }
                }
            }
            Button("Play Next", systemImage: "text.line.first.and.arrowtriangle.forward") { model.playNext(ref) }
            Button("Play Last", systemImage: "text.line.last.and.arrowtriangle.forward") { model.playLast(ref) }
        }
        .disabled(!episode.hasAudio)
        Divider()
        if !isOnPage { SaveMenuItem(ref: ref) }
        AddToPlaylistMenu(ref: ref)
        if !isOnPage {
            DownloadMenuItems(ref: ref)
                .disabled(!episode.hasAudio)
        }
        TranscriptButton(ref: ref)
        ShareEpisodeLink(episode: episode)
        Divider()
        if episode.state == .played {
            Button("Mark as Unplayed", systemImage: "circle") { model.setPlayed(ref, false) }
        } else {
            Button("Mark as Played", systemImage: "checkmark.circle") { model.setPlayed(ref, true) }
        }
        Divider()
        SummaryMenuItems(ref: ref, hasAudio: episode.hasAudio)
    }
}

/// Hands an episode to another app, by itself or at a moment: its page, with its
/// name beside it. Nothing at all when nothing is known that could be shared.
struct ShareEpisodeLink: View {
    let episode: EpisodeSummary
    var positionSec: Int64?

    var body: some View {
        if let shared = episode.shared(at: positionSec) {
            let title = positionSec.map { "Share from \(BookmarkedEpisode.moment($0))…" } ?? "Share…"
            let text = shared.text ?? ""
            if let link = shared.link.flatMap(URL.init(string:)) {
                ShareLink(item: link, subject: Text(text), message: Text(text)) {
                    Label(title, systemImage: "square.and.arrow.up")
                }
            } else {
                ShareLink(item: text) { Label(title, systemImage: "square.and.arrow.up") }
            }
        }
    }
}

/// The player bar's share button: the episode, or the moment it is at.
struct ShareMenu: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if let ref = model.player.episode?.ref {
            WithEpisodes([ref]) { index in
                Menu("Share", systemImage: "square.and.arrow.up") {
                    if let episode = index.summary(ref) {
                        ShareEpisodeLink(episode: episode)
                        ShareEpisodeLink(episode: episode, positionSec: max(1, Int64(model.player.position)))
                    }
                    Button("Share a Clip…", systemImage: "scissors") { model.clipThisMoment() }
                }
            }
            .labelStyle(.iconOnly)
            .menuStyle(.button)
            .buttonStyle(.borderless)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Share the episode, this moment in it, or a clip")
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
