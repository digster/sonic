import SonicSpotify
import SwiftUI

/// What an import came to, and everything that stayed behind, so that nothing
/// goes missing unseen.
struct SpotifyResultPage: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismissWindow) private var dismissWindow
    let session: SpotifyImport
    let summary: ImportSummary

    var body: some View {
        let withoutFeed = session.showsWithoutFeed
        let unmatched = session.unmatchedEpisodes
        Form {
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    Label {
                        Text(isClean ? "Your Spotify library is here" : "Most of your Spotify library is here")
                    } icon: {
                        Image(systemName: isClean ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                            .foregroundStyle(isClean ? .green : .orange)
                    }
                    .font(.title2.weight(.semibold))
                    ForEach(facts, id: \.self) { Text($0).foregroundStyle(.secondary) }
                }
                .padding(.vertical, 4)
            }
            if !isClean {
                Section {
                    ForEach(summary.failures) { failure in
                        LeftBehindRow(title: failure.show.name, detail: failure.reason, page: failure.show.url)
                    }
                    if let failure = summary.playlistFailure {
                        LeftBehindRow(title: "The playlist could not be made", detail: failure, page: nil)
                    }
                } header: {
                    HStack {
                        Text("Could not be added")
                        Spacer()
                        Button("Try Again") {
                            Task {
                                await session.retryFailures()
                                model.tellSpotify()
                            }
                        }
                    }
                }
            }
            if !withoutFeed.isEmpty {
                Section {
                    ForEach(withoutFeed) { entry in
                        LeftBehindRow(title: entry.show.name, detail: entry.show.publisher, page: entry.show.url)
                    }
                } header: {
                    Text("Shows without a feed (\(withoutFeed.count))")
                } footer: {
                    Text("These may be only on Spotify. If you find a show’s feed address, follow it with ⌘N.")
                        .foregroundStyle(.secondary)
                }
            }
            if !unmatched.isEmpty {
                Section("Saved episodes that stay on Spotify (\(unmatched.count))") {
                    ForEach(unmatched) { entry in
                        LeftBehindRow(title: entry.episode.name, detail: detail(of: entry), page: entry.episode.url)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            ImportFooter {
                if !isClean || !withoutFeed.isEmpty || !unmatched.isEmpty {
                    Button("Copy What Stayed Behind") {
                        Pasteboard.copy(SpotifyText.leftBehind(session, summary))
                    }
                }
                Spacer()
                if let playlist = summary.playlist {
                    Button("Open Playlist") {
                        model.search.clear()
                        model.selection = .playlist(playlist.id)
                        openWindow(id: SonicApp.libraryWindow)
                        dismissWindow(id: SpotifyImportModel.window)
                    }
                }
                Button("Done") { dismissWindow(id: SpotifyImportModel.window) }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
            }
        }
    }

    private var isClean: Bool { summary.failures.isEmpty && summary.playlistFailure == nil }

    private var facts: [String] {
        var facts: [String] = []
        if summary.followed > 0 { facts.append("Followed \(SpotifyText.shows(summary.followed)).") }
        if summary.alreadyFollowed > 0 {
            let verb = summary.alreadyFollowed == 1 ? "was" : "were"
            facts.append("\(SpotifyText.shows(summary.alreadyFollowed)) \(verb) already in your library.")
        }
        if let playlist = summary.playlist {
            facts.append("Made the playlist “\(playlist.name)” with \(SpotifyText.episodes(playlist.episodeCount)).")
        }
        return facts
    }

    private func detail(of entry: ImportEpisode) -> String {
        guard case .unmatched(let reason) = entry.status else { return entry.episode.show.name }
        return "\(entry.episode.show.name) · \(SpotifyText.reason(reason))"
    }
}

/// Something that did not come along, with its page on Spotify.
private struct LeftBehindRow: View {
    let title: String
    let detail: String?
    let page: String?

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                if let detail {
                    Text(detail)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .textSelection(.enabled)
            Spacer(minLength: 8)
            if let page = page.flatMap(URL.init(string:)) {
                Link(destination: page) { Image(systemName: "arrow.up.forward.square") }
                    .help("Open on Spotify")
                    .accessibilityLabel("Open \(title) on Spotify")
            }
        }
    }
}
