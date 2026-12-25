import SonicLibrary
import SonicPlayback
import SwiftData
import SwiftUI

/// The Settings window's tabs, in their order.
enum SettingsTab: CaseIterable, Identifiable {
    case general
    case playback
    case summaries
    case appearance
    case drive
    case spotify

    var id: Self { self }

    var title: LocalizedStringKey {
        switch self {
        case .general: "General"
        case .playback: "Playback"
        case .summaries: "Summaries"
        case .appearance: "Appearance"
        case .drive: "Google Drive"
        case .spotify: "Spotify"
        }
    }

    var systemImage: String {
        switch self {
        case .general: "gearshape"
        case .playback: "play.circle"
        case .summaries: "text.append"
        case .appearance: "paintpalette"
        case .drive: "externaldrive"
        case .spotify: "music.note"
        }
    }
}

/// The Settings window (⌘,): a tab for each subject, the window as tall as the one that is open.
struct SettingsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        TabView(selection: $model.settingsTab) {
            ForEach(SettingsTab.allCases) { tab in
                Tab(tab.title, systemImage: tab.systemImage, value: tab) { SettingsPage(tab: tab) }
            }
        }
    }
}

/// What one tab holds. Its name is the window's title, so a lone section goes without a heading.
struct SettingsPage: View {
    @Environment(AppModel.self) private var model
    let tab: SettingsTab

    var body: some View {
        Form {
            switch tab {
            case .general:
                ChecksSection(refresher: model.refresher)
                DownloadsSection(settings: model.downloads.settings)
            case .playback: PlaybackSection()
            case .summaries: SummarySettingsSection()
            case .appearance: AppearanceSection(appearance: model.appearance)
            case .drive: DriveSyncSection()
            case .spotify:
                SpotifySavesSection()
                SpotifySettingsSection()
            }
        }
        .formStyle(.grouped)
        .frame(width: 500)
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// How often Sonic checks for new episodes, and what the last check came to.
private struct ChecksSection: View {
    @Environment(AppModel.self) private var model
    @Query(Show.withFailedCheck()) private var failed: [Show]
    @State private var isFailedShown = false
    let refresher: Refresher

    var body: some View {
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
            // Here, not on the row below, which goes once the last of them works.
            .sheet(isPresented: $isFailedShown) { FailedChecksSheet() }
            if !failed.isEmpty {
                Button {
                    isFailedShown = true
                } label: {
                    LabeledContent("Problems") {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text(FailedChecksText.count(failed.count))
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.semibold))
                                .accessibilityHidden(true)
                        }
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .help("See which, and why")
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
    }
}

/// Skip lengths, the sound, and the player in the menu bar.
private struct PlaybackSection: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let playback = model.player.settings
        let menuBar = model.menuBar
        Section {
            Picker("Skip back", selection: Binding(get: { playback.skipBackSec }, set: { playback.setSkipBack($0) })) {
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
        } footer: {
            Text(
                "Trim silence shortens the pauses in downloaded episodes. Voice boost evens out quiet and loud voices."
            )
            .foregroundStyle(.secondary)
        }
    }
}

/// What is downloaded by itself, and how long it stays.
private struct DownloadsSection: View {
    let settings: DownloadSettings

    var body: some View {
        Section {
            Picker(
                "Download new episodes",
                selection: Binding(get: { settings.automatic }, set: { settings.setAutomatic($0) })
            ) {
                Text("Never").tag(AutoDownload.off)
                Text("The newest of each show").tag(AutoDownload.latest)
                Text("All new episodes").tag(AutoDownload.all)
            }
            Toggle(
                "Remove downloads once played",
                isOn: Binding(get: { settings.removePlayed }, set: { settings.setRemovePlayed($0) }))
        } header: {
            Text("Downloads")
        } footer: {
            Text("New means published in the last week. Downloads stay on this Mac.")
                .foregroundStyle(.secondary)
        }
    }
}

/// Something a service has to say in Settings, with what can be done about it underneath.
struct SettingsMessage<Actions: View>: View {
    let text: String
    let isError: Bool
    let actions: Actions

    init(text: String, isError: Bool = true, @ViewBuilder actions: () -> Actions = { EmptyView() }) {
        self.text = text
        self.isError = isError
        self.actions = actions()
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: isError ? "exclamationmark.triangle" : "wifi.slash")
                .foregroundStyle(isError ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 8) {
                Text(text).textSelection(.enabled)
                actions
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
