import SonicLibrary
import SonicModel
import SonicPlayback
import SwiftUI

// The pieces the window's player bar and the menu-bar player share, so both
// look and behave the same (plan: "the same scrubber and controls").

/// Skip back, play or pause, skip forward. The skip icons carry the lengths
/// set in Settings.
struct TransportButtons: View {
    @Environment(AppModel.self) private var model
    var large = false

    var body: some View {
        let player = model.player
        HStack(spacing: large ? 18 : 14) {
            Button(
                "Skip Back \(player.settings.skipBackSec) Seconds",
                systemImage: "gobackward.\(player.settings.skipBackSec)"
            ) {
                player.skipBack()
            }
            .help("Skip back \(player.settings.skipBackSec) seconds (⌘←)")
            Button(player.isPlaying ? "Pause" : "Play", systemImage: player.isPlaying ? "pause.fill" : "play.fill") {
                player.playOrPause()
            }
            .font(large ? .title : .title2)
            .frame(width: large ? 34 : 28)
            .help(player.isPlaying ? "Pause (Space)" : "Play (Space)")
            Button(
                "Skip Forward \(player.settings.skipForwardSec) Seconds",
                systemImage: "goforward.\(player.settings.skipForwardSec)"
            ) {
                player.skipForward()
            }
            .help("Skip forward \(player.settings.skipForwardSec) seconds (⌘→)")
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.borderless)
        .font(large ? .title2 : .title3)
        .disabled(player.episode == nil)
    }
}

/// The place in the episode: a slider with the time played and the time left.
/// Dragging shows where the drop will land and moves there on release, so the
/// episode does not stutter through every place on the way.
struct Scrubber: View {
    @Environment(AppModel.self) private var model
    @State private var dragged: Double?

    var body: some View {
        let player = model.player
        let duration = player.duration ?? 0
        let shown = dragged ?? player.position
        VStack(spacing: 2) {
            Slider(
                value: Binding(get: { min(shown, max(duration, 1)) }, set: { dragged = $0 }),
                in: 0...max(duration, 1)
            ) { editing in
                if !editing, let target = dragged {
                    player.seek(to: target)
                    dragged = nil
                }
            }
            .controlSize(.mini)
            .disabled(player.duration == nil)
            .accessibilityLabel("Place in the episode")
            .accessibilityValue(Formatting.clock(shown))
            .overlay(alignment: .bottom) {
                if !player.ads.isEmpty, duration > 0 { AdMarks(ads: player.ads, duration: duration) }
            }
            HStack {
                Text(Formatting.clock(shown))
                Spacer()
                if player.ad != nil || player.skippedAd != nil {
                    AdNotice(player: player)
                } else if let chapter = chapterTitle(at: shown) {
                    Text(chapter)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                Spacer()
                Text(player.duration.map { "−" + Formatting.clock(max(0, $0 - shown)) } ?? "")
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
        }
    }

    private func chapterTitle(at seconds: Double) -> String? {
        let chapters = model.player.chapters
        guard let index = Chapters.index(in: chapters, at: Int64(seconds * 1000)) else { return nil }
        return chapters[index].title ?? "Chapter \(index + 1)"
    }
}

/// The speed: the presets, a step faster or slower, and back to normal.
struct SpeedMenu: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let player = model.player
        Menu {
            ForEach(Speed.presets, id: \.self) { speed in
                Toggle(
                    Speed.label(speed),
                    isOn: Binding(get: { player.speed == speed }, set: { _ in player.setSpeed(speed) }))
            }
            Divider()
            Button("Faster") { player.setSpeed(player.speed + Speed.step) }
                .disabled(player.speed >= player.rates.upperBound)
            Button("Slower") { player.setSpeed(player.speed - Speed.step) }
                .disabled(player.speed <= player.rates.lowerBound)
            Divider()
            SoundToggles(player: player)
                .disabled(model.outputs.speaker != nil)  // a speaker has neither
            SkipAdsToggle(player: player)
        } label: {
            Text(Speed.label(player.speed))
                .monospacedDigit()
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Speed, trim silence, voice boost and skipping ads")
        .accessibilityLabel("Speed, \(Speed.label(player.speed))")
    }
}

/// Trim silence and voice boost, for the speed menu, the Controls menu and Settings.
struct SoundToggles: View {
    let player: Player

    var body: some View {
        let sound = player.settings.sound
        Toggle(
            "Trim Silence",
            isOn: Binding(
                get: { sound.trimsSilence },
                set: { player.setSound(SoundSettings(trimsSilence: $0, boostsVoice: sound.boostsVoice)) }))
        Toggle(
            "Voice Boost",
            isOn: Binding(
                get: { sound.boostsVoice },
                set: { player.setSound(SoundSettings(trimsSilence: sound.trimsSilence, boostsVoice: $0)) }))
    }
}

/// The sleep timer: minutes, the end of the episode or of the chapter, or off.
struct SleepMenu: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let player = model.player
        let timer = player.sleepTimer
        Menu {
            ForEach(SleepSetting.minuteChoices, id: \.self) { minutes in
                Button("\(minutes) Minutes") { player.setSleep(.minutes(minutes)) }
            }
            Button("End of Episode") { player.setSleep(.endOfEpisode) }
            if !player.chapters.isEmpty {
                Button("End of Chapter") { player.setSleep(.endOfChapter) }
            }
            if timer != nil {
                Divider()
                Button("Turn Off") { player.setSleep(nil) }
            }
        } label: {
            Label(label(timer), systemImage: timer == nil ? "moon" : "moon.fill")
                .labelStyle(.iconOnly)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help(label(timer))
    }

    private func label(_ timer: SleepTimer?) -> String {
        guard let timer else { return "Sleep timer" }
        return switch timer.setting {
        case .minutes:
            "Sleep timer: \(timer.deadline.map { $0.date.formatted(date: .omitted, time: .shortened) } ?? "")"
        case .endOfEpisode: "Sleep timer: end of episode"
        case .endOfChapter: "Sleep timer: end of chapter"
        }
    }
}

/// The episode's chapters, to jump to one.
struct ChaptersMenu: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let player = model.player
        if !player.chapters.isEmpty {
            Menu {
                ForEach(Array(player.chapters.enumerated()), id: \.offset) { index, chapter in
                    Toggle(
                        "\(Formatting.clock(chapter.start))  \(chapter.title ?? "Chapter \(index + 1)")",
                        isOn: Binding(
                            get: { player.chapterIndex == index }, set: { _ in player.seek(to: chapter.start) }))
                }
            } label: {
                Label("Chapters", systemImage: "list.bullet")
                    .labelStyle(.iconOnly)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Chapters")
        }
    }
}

/// The volume where the sound comes out: Sonic's own on this Mac, or the chosen speaker's.
/// The icon mutes; muted, the slider is at its end, and moving it is heard again.
struct VolumeControl: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let outputs = model.outputs
        let shown = outputs.isMuted ? 0 : outputs.volume
        HStack(spacing: 6) {
            Button(outputs.isSilent ? "Unmute" : "Mute", systemImage: icon(shown)) { outputs.toggleMute() }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                // The waves come and go; the slider stays where it is.
                .frame(width: 20, alignment: .leading)
                .help(outputs.isSilent ? "Unmute (⇧⌘↓)" : "Mute (⇧⌘↓)")
            Slider(value: Binding(get: { shown }, set: { outputs.setVolume($0) }), in: 0...1)
                .controlSize(.mini)
                .help(outputs.speaker.map { "Volume of \($0.name) (⌘↑, ⌘↓)" } ?? "Volume (⌘↑, ⌘↓)")
                .accessibilityLabel(outputs.speaker.map { "Volume of \($0.name)" } ?? "Volume")
                .accessibilityValue(shown.formatted(.percent.precision(.fractionLength(0))))
        }
    }

    private func icon(_ volume: Double) -> String {
        switch volume {
        case ...0: "speaker.slash.fill"
        case ..<0.34: "speaker.wave.1.fill"
        case ..<0.67: "speaker.wave.2.fill"
        default: "speaker.wave.3.fill"
        }
    }
}
