import SonicLibrary
import SonicPlayback
import SwiftUI

/// The Settings window (⌘,): how often Sonic checks for new episodes,
/// playback (skip lengths, the menu-bar player), downloads, summaries and ads, the theme, Drive sync and the
/// Spotify import.
struct SettingsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let refresher = model.refresher
        let playback = model.player.settings
        let downloads = model.downloads.settings
        let menuBar = model.menuBar
        Form {
            Section {
                Picker(
                    "Check for new episodes",
                    selection: Binding(get: { refresher.interval }, set: { refresher.setInterval($0) })
                ) {
                    ForEach(RefreshInterval.allCases) { interval in
                        Text(interval.title).tag(interval)
                    }
                }
                LabeledContent("Last checked") {
                    if refresher.isRefreshing {
                        Text("Checking now…")
                    } else if let last = refresher.lastCheck {
                        Text(last, format: .relative(presentation: .named))
                    } else {
                        Text("Never")
                    }
                }
                if refresher.lastFailures > 0 {
                    LabeledContent("Problems") {
                        Text(
                            refresher.lastFailures == 1
                                ? "1 show could not be checked" : "\(refresher.lastFailures) shows could not be checked"
                        )
                    }
                }
            } footer: {
                HStack {
                    Text("Sonic also checks each time it opens.")
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Check Now") { model.refreshAll() }
                        .disabled(refresher.isRefreshing)
                }
            }
            Section {
                Picker(
                    "Skip back", selection: Binding(get: { playback.skipBackSec }, set: { playback.setSkipBack($0) })
                ) {
                    ForEach(PlaybackSettings.skipBackChoices, id: \.self) { Text("\($0) seconds").tag($0) }
                }
                Picker(
                    "Skip forward",
                    selection: Binding(get: { playback.skipForwardSec }, set: { playback.setSkipForward($0) })
                ) {
                    ForEach(PlaybackSettings.skipForwardChoices, id: \.self) { Text("\($0) seconds").tag($0) }
                }
                SoundToggles(player: model.player)
                Toggle(
                    "Show the player in the menu bar",
                    isOn: Binding(get: { menuBar.isShown }, set: { menuBar.setShown($0) }))
            } header: {
                Text("Playback")
            } footer: {
                Text(
                    "Trim silence shortens the pauses in downloaded episodes. Voice boost evens out quiet and loud voices."
                )
                .foregroundStyle(.secondary)
            }
            Section {
                Picker(
                    "Download new episodes",
                    selection: Binding(get: { downloads.automatic }, set: { downloads.setAutomatic($0) })
                ) {
                    Text("Never").tag(AutoDownload.off)
                    Text("The newest of each show").tag(AutoDownload.latest)
                    Text("All new episodes").tag(AutoDownload.all)
                }
                Toggle(
                    "Remove downloads once played",
                    isOn: Binding(get: { downloads.removePlayed }, set: { downloads.setRemovePlayed($0) }))
            } header: {
                Text("Downloads")
            } footer: {
                Text("New means published in the last week. Downloads stay on this Mac.")
                    .foregroundStyle(.secondary)
            }
            SummarySettingsSection()
            AppearanceSection(appearance: model.appearance)
            DriveSyncSection()
            SpotifySettingsSection()
        }
        .formStyle(.grouped)
        .frame(width: 480)
        .fixedSize(horizontal: false, vertical: true)
    }
}
