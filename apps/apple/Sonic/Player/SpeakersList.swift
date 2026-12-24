import SonicModel
import SonicPlayback
import SwiftUI

/// Where the sound comes out: a button that opens the list of speakers. Beside the
/// sleep timer in the player, as on the phone; filled while a speaker is chosen.
struct SpeakersButton: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        let outputs = model.outputs
        Button(label(outputs), systemImage: outputs.speaker == nil ? "hifispeaker" : "hifispeaker.fill") {
            model.isSpeakersListShown.toggle()
        }
        .labelStyle(.iconOnly)
        .help(label(outputs) + " (⌘K)")
        .popover(isPresented: $model.isSpeakersListShown, arrowEdge: .top) {
            SpeakersList()
                .themedWindow(model.appearance)
                .environment(model)
        }
    }

    private func label(_ outputs: SoundOutputs) -> String {
        outputs.speaker.map { "Playing on \($0.name)" } ?? "Play on a speaker"
    }
}

/// This Mac and the speakers in reach, with what each is busy with, and the volume of
/// the one that plays. Speakers are looked for only while it is open.
struct SpeakersList: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let outputs = model.outputs
        VStack(alignment: .leading, spacing: 2) {
            Text("Play on")
                .font(.headline)
                .padding(.horizontal, 8)
                .padding(.bottom, 4)

            SpeakerRow(
                name: "This Mac", systemImage: "laptopcomputer", detail: nil, isChosen: outputs.speaker == nil,
                isConnecting: false
            ) {
                Task { await outputs.chooseMac() }
            }
            ForEach(devices(outputs)) { device in
                SpeakerRow(
                    name: device.name, systemImage: icon(device.kind),
                    detail: detail(of: device, outputs), isChosen: outputs.speaker?.id == device.id,
                    isConnecting: outputs.connecting?.id == device.id
                ) {
                    Task { await outputs.choose(device) }
                }
            }

            if let problem = outputs.problem {
                Label(problem, systemImage: "exclamationmark.triangle")
                    .font(.callout)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(8)
            }
            if outputs.speaker != nil {
                Divider().padding(.vertical, 6)
                SpeakerVolume(outputs: outputs)
                    .padding(.horizontal, 8)
            }
            footer(outputs)
        }
        .padding(10)
        .frame(width: 300)
        .onAppear { outputs.startLooking() }
        .onDisappear { outputs.stopLooking() }
    }

    /// The chosen one stays in the list also when it does not answer the search.
    private func devices(_ outputs: SoundOutputs) -> [SpeakerDevice] {
        guard let chosen = outputs.speaker, !outputs.found.contains(where: { $0.id == chosen.id }) else {
            return outputs.found
        }
        return [chosen] + outputs.found
    }

    private func icon(_ kind: SpeakerDevice.Kind) -> String {
        switch kind {
        case .speaker: "hifispeaker"
        case .group: "hifispeaker.2"
        case .tv: "tv"
        }
    }

    private func detail(of device: SpeakerDevice, _ outputs: SoundOutputs) -> String? {
        if outputs.connecting?.id == device.id { return "Connecting…" }
        guard outputs.speaker?.id != device.id else { return nil }
        switch outputs.activities[device.id] {
        case .episode(let title, let isPlaying):
            // What it means comes first: a long title is cut short.
            let state = isPlaying ? "Playing from another device" : "Paused by another device"
            return title.map { "\(state): “\($0)”" } ?? state
        case .app(let name): return "Busy with \(name)"
        case nil: return nil
        }
    }

    @ViewBuilder private func footer(_ outputs: SoundOutputs) -> some View {
        switch outputs.search {
        case .notAllowed:
            VStack(alignment: .leading, spacing: 6) {
                Text("macOS does not let Sonic look for speakers. Allow it under Privacy & Security, Local Network.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Link("Open System Settings", destination: Self.settings)
                    .buttonStyle(.themedLink)
            }
            .padding(8)
        case .looking where outputs.found.isEmpty, .off where outputs.found.isEmpty:
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Looking for Google Cast speakers…")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            .padding(8)
        default: EmptyView()
        }
    }

    private static let settings = URL(
        string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_LocalNetwork")!
}

/// One place to play on; the whole row chooses it.
private struct SpeakerRow: View {
    let name: String
    let systemImage: String
    let detail: String?
    let isChosen: Bool
    let isConnecting: Bool
    let choose: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: choose) {
            HStack(spacing: 10) {
                Image(systemName: systemImage)
                    .font(.title3)
                    .frame(width: 24)
                    .foregroundStyle(isChosen ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                VStack(alignment: .leading, spacing: 1) {
                    Text(name)
                        .fontWeight(isChosen ? .semibold : .regular)
                        .lineLimit(1)
                    if let detail {
                        Text(detail)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 0)
                if isConnecting {
                    ProgressView().controlSize(.small)
                } else if isChosen {
                    Image(systemName: "checkmark").foregroundStyle(.tint)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, minHeight: 34, alignment: .leading)
            .background(isHovered ? AnyShapeStyle(.quaternary) : AnyShapeStyle(.clear), in: .rect(cornerRadius: 6))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }
}

/// The speaker's own volume: the Mac's keys turn only the Mac's.
private struct SpeakerVolume: View {
    let outputs: SoundOutputs

    var body: some View {
        HStack(spacing: 8) {
            Button(
                outputs.isMuted ? "Unmute the Speaker" : "Mute the Speaker",
                systemImage: outputs.isMuted ? "speaker.slash.fill" : "speaker.fill"
            ) {
                outputs.setMuted(!outputs.isMuted)
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
            .frame(width: 20)
            Slider(value: Binding(get: { outputs.volume }, set: { outputs.setVolume($0) }), in: 0...1)
                .controlSize(.small)
                .accessibilityLabel("Volume of the speaker")
            Image(systemName: "speaker.wave.3.fill")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
        }
    }
}

/// The speaker's name under the episode, in the bar and the menu-bar player.
struct SpeakerName: View {
    let outputs: SoundOutputs

    var body: some View {
        if let speaker = outputs.speaker {
            Label(speaker.name, systemImage: "hifispeaker.fill")
                .font(.caption)
                .foregroundStyle(.tint)
                .lineLimit(1)
                .accessibilityLabel("Playing on \(speaker.name)")
        }
    }
}
