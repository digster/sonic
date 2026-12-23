import SonicLibrary
import SonicPlayback
import SwiftUI

/// The show whose settings sheet is open, with its settings as they were then.
struct ShowSettingsRequest: Identifiable, Equatable {
    let showID: String
    let title: String
    let settings: ShowSettings

    var id: String { showID }

    init(_ show: Show) {
        showID = show.showID
        title = show.title ?? show.feedURL
        settings = ShowSettings(show)
    }
}

/// A show's own settings: its speed, what to skip at both ends of its
/// episodes, which chapters to skip, and what to download. They sync, so they hold on the phone too.
struct ShowSettingsSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    private let request: ShowSettingsRequest
    @State private var settings: ShowSettings

    init(request: ShowSettingsRequest) {
        self.request = request
        _settings = State(initialValue: request.settings)
    }

    var body: some View {
        let general = model.player.settings.speed
        VStack(spacing: 0) {
            Form {
                Section {
                    Toggle(
                        "Its own speed",
                        isOn: Binding(
                            get: { settings.playbackSpeed != nil },
                            set: { settings.playbackSpeed = $0 ? general : nil }))
                    if let speed = settings.playbackSpeed {
                        LabeledContent("Speed") {
                            HStack {
                                Slider(
                                    value: Binding(
                                        get: { speed }, set: { settings.playbackSpeed = Speed.clamped($0) }),
                                    in: Speed.range
                                )
                                .labelsHidden()
                                .accessibilityLabel("Speed")
                                Text(Speed.label(speed))
                                    .monospacedDigit()
                                    .frame(width: 40, alignment: .trailing)
                            }
                            .frame(width: 220)
                        }
                    }
                } header: {
                    Text(request.title)
                        .lineLimit(1)
                } footer: {
                    Text(
                        settings.playbackSpeed == nil
                            ? "Plays at the speed you chose last, now \(Speed.label(general))."
                            : "Changing the speed while this show plays changes it here."
                    )
                    .foregroundStyle(.secondary)
                }
                Section {
                    SecondsField(title: "Skip at the start", seconds: $settings.skipIntroSec)
                    SecondsField(title: "Skip at the end", seconds: $settings.skipOutroSec)
                } footer: {
                    Text("An episode counts as played where the skip at its end begins.")
                        .foregroundStyle(.secondary)
                }
                SkipChaptersSection(rules: $settings.skipChapters)
                Section {
                    Picker("Download new episodes", selection: $settings.autoDownload) {
                        Text("As in Settings").tag(String?.none)
                        Text("Never").tag(String?.some(AutoDownload.off.rawValue))
                        Text("The newest").tag(String?.some(AutoDownload.latest.rawValue))
                        Text("All of them").tag(String?.some(AutoDownload.all.rawValue))
                        if let other = settings.autoDownload, AutoDownload(rawValue: other) == nil {
                            Text("Set by a newer Sonic").tag(String?.some(other))
                        }
                    }
                }
            }
            .formStyle(.grouped)
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Save") {
                    model.saveSettings(of: request.showID, settings)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
            .padding([.horizontal, .bottom], 20)
        }
        .frame(width: 440)
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// A number of seconds, typed or stepped; none is 0.
///
/// The field holds text, not a formatted number: that one hands its value over
/// only when editing ends, which a click on Save does not do.
struct SecondsField: View {
    let title: LocalizedStringKey
    @Binding var seconds: Int64?

    /// The seconds in what was typed: its digits, up to the longest skip.
    static func seconds(typed: String) -> Int64? {
        let digits = typed.filter { ("0"..."9").contains($0) }
        guard !digits.isEmpty else { return nil }
        // Too many digits for a number are more than the longest skip.
        let value = min(Int64(digits) ?? .max, ShowSettings.longestSkip)
        return value > 0 ? value : nil
    }

    var body: some View {
        let text = Binding(get: { seconds.map(String.init) ?? "" }, set: { seconds = Self.seconds(typed: $0) })
        let value = Binding(get: { seconds ?? 0 }, set: { seconds = $0 > 0 ? $0 : nil })
        LabeledContent(title) {
            HStack(spacing: 6) {
                TextField(title, text: text, prompt: Text(verbatim: "0"))
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    .multilineTextAlignment(.trailing)
                    .monospacedDigit()
                    .frame(width: 56)
                Text("seconds")
                    .foregroundStyle(.secondary)
                Stepper(title, value: value, in: 0...ShowSettings.longestSkip, step: 5)
                    .labelsHidden()
            }
        }
    }
}
