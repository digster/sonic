import SonicLibrary
import SonicModel
import SwiftData
import SwiftUI

/// An episode's page: artwork, show, title, date, length and state, then its
/// show notes with working links. Play, Save and the other actions arrive with
/// playback and sync.
struct EpisodeView: View {
    @Query private var matches: [Episode]
    @State private var notes: AttributedString?

    init(showID: String, guid: String) {
        _matches = Query(Episode.withKey(showID: showID, guid: guid))
    }

    var body: some View {
        if let episode = matches.first {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    header(episode)
                    Divider()
                    if let notes, !notes.characters.isEmpty {
                        Text(notes)
                            .textSelection(.enabled)
                            .lineSpacing(3)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    } else if episode.showNotes == nil {
                        Text("No show notes.")
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: 760, alignment: .leading)
                .padding(24)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .navigationTitle(episode.title ?? "Episode")
            .task(id: episode.showNotes) {
                notes = episode.showNotes.map(ShowNotes.attributed)
            }
        } else {
            ContentUnavailableView(
                "Episode not found", systemImage: "questionmark.circle",
                description: Text("It is no longer in your library."))
        }
    }

    private func header(_ episode: Episode) -> some View {
        HStack(alignment: .top, spacing: 20) {
            Artwork(
                address: episode.imageURL ?? episode.show?.imageURL, title: episode.show?.title, size: 140)
            VStack(alignment: .leading, spacing: 8) {
                if let show = episode.show {
                    NavigationLink(value: Route.show(show.showID)) {
                        Text(show.title ?? show.feedURL)
                    }
                    .buttonStyle(.link)
                }
                Text(episode.title ?? "Untitled episode")
                    .font(.title.weight(.bold))
                    .textSelection(.enabled)
                HStack(spacing: 6) {
                    EpisodeStateMark(state: episode.state)
                    Text(details(episode))
                        .foregroundStyle(.secondary)
                }
                if !episode.inFeed {
                    Label("No longer in the show's feed", systemImage: "info.circle")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                if let link = episode.link, ShowNotes.isWebOrMail(link), let url = URL(string: link) {
                    Link(destination: url) {
                        Label("Open Episode Page", systemImage: "safari")
                    }
                    .padding(.top, 4)
                }
            }
            Spacer(minLength: 0)
        }
    }

    /// "S2 E5 · Trailer · 18 Dec 2026 · 52 min", leaving out what the feed does not say.
    private func details(_ episode: Episode) -> String {
        let number: String? =
            switch (episode.seasonNumber, episode.episodeNumber) {
            case (let season?, let number?): "S\(season) E\(number)"
            case (nil, let number?): "Episode \(number)"
            default: nil
            }
        let kind = episode.episodeType.flatMap { $0 == "full" ? nil : $0.capitalized }
        let length: String? =
            if case .inProgress(let position, let duration) = episode.state {
                Formatting.remaining(positionSec: position, durationSec: duration)
            } else {
                Formatting.duration(episode.durationSec)
            }
        return [number, kind, Formatting.date(episode.publishedAt), length].compactMap(\.self)
            .joined(separator: " · ")
    }
}
