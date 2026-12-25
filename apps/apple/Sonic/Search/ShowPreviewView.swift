import SonicDirectory
import SonicLibrary
import SonicModel
import SwiftData
import SwiftUI

/// A show that is not followed yet, read from its feed: what a search result
/// opens. It shows the directory's details at once, then the feed's: the
/// description and every episode, with Follow. Nothing is stored until Follow.
struct ShowPreviewView: View {
    @Environment(AppModel.self) private var model
    let request: ShowPreviewRequest
    @State private var result: PreviewResult?
    @Query private var shows: [Show]

    var body: some View {
        List {
            Section {
                PreviewHeader(
                    request: request, preview: preview,
                    followedID: followedID
                )
                .listRowSeparator(.hidden)
            }
            switch result {
            case nil:
                Section {
                    HStack {
                        Spacer()
                        ProgressView("Reading the feed…")
                        Spacer()
                    }
                    .padding(.vertical, 24)
                }
            case .failed(let reason):
                Section {
                    ContentUnavailableView {
                        Label("The Feed Couldn’t Be Read", systemImage: "exclamationmark.triangle")
                    } description: {
                        Text(reason)
                    } actions: {
                        Button("Try Again") { Task { await load() } }
                    }
                }
            case .preview(let preview):
                Section(preview.episodes.count == 1 ? "1 Episode" : "\(preview.episodes.count) Episodes") {
                    ForEach(preview.episodes) { episode in
                        PreviewEpisodeRow(episode: episode)
                    }
                }
            }
        }
        .navigationTitle(preview?.title ?? request.listing?.title ?? "Show")
        .task(id: request.feedURL) { await load() }
    }

    private var preview: FeedPreview? {
        if case .preview(let preview) = result { preview } else { nil }
    }

    /// The show's id when it is in the library: by the feed's own id once read,
    /// else by the address it was found at.
    private var followedID: String? {
        if let preview, shows.contains(where: { $0.showID == preview.showID }) { return preview.showID }
        return FollowedShows(
            library: shows.map { ($0.feedURL, $0.showID) }, followedFromSearch: model.search.followedFeeds
        )
        .showID(forFeed: request.feedURL)
    }

    private func load() async {
        result = nil
        result = await model.library.preview(request.feedURL)
    }
}

/// The top of the preview: artwork, name, author, description, and Follow.
private struct PreviewHeader: View {
    @Environment(AppModel.self) private var model
    let request: ShowPreviewRequest
    let preview: FeedPreview?
    let followedID: String?
    @State private var summaryExpanded = false
    @State private var summary: AttributedString?

    var body: some View {
        HStack(alignment: .top, spacing: 20) {
            Artwork(address: preview?.imageURL ?? request.listing?.artworkURL, title: title, size: ArtworkSize.page)
            VStack(alignment: .leading, spacing: 8) {
                Text(title ?? request.feedURL)
                    .font(.largeTitle.weight(.bold))
                    .lineLimit(3)
                    .textSelection(.enabled)
                if !byline.isEmpty {
                    Text(byline)
                        .foregroundStyle(.secondary)
                }
                if let summary, !summary.characters.isEmpty {
                    Text(summary)
                        .lineLimit(summaryExpanded ? nil : 3)
                        .textSelection(.enabled)
                    Button(summaryExpanded ? "Less" : "More") { summaryExpanded.toggle() }
                        .buttonStyle(.themedLink)
                }
                HStack {
                    FollowButton(feedURL: request.feedURL, followedID: followedID, prominent: true)
                    if let followedID {
                        Button("Open Show") { model.open(.show(followedID)) }
                    }
                    if let link = preview?.link, ShowNotes.isWebOrMail(link), let url = URL(string: link) {
                        Link("Website", destination: url)
                            .buttonStyle(.themedLink)
                    }
                }
                .padding(.top, 4)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 8)
        .task(id: preview?.summary) {
            summary = preview?.summary.map { ShowNotes.attributed($0) }
        }
    }

    private var title: String? { preview?.title ?? request.listing?.title }

    /// "Wren Audio · History".
    private var byline: String {
        [preview?.author ?? request.listing?.author, request.listing?.genre].compactMap(\.self)
            .joined(separator: " · ")
    }
}

/// One episode of a previewed show: its title, date and length.
private struct PreviewEpisodeRow: View {
    let episode: PreviewEpisode

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(episode.title ?? "Untitled episode")
                .lineLimit(2)
            if !details.isEmpty {
                Text(details)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 3)
        .accessibilityElement(children: .combine)
    }

    /// "18 Dec · 52 min".
    private var details: String {
        [Formatting.date(episode.publishedAt?.millisecondsSinceEpoch), Formatting.duration(episode.durationSec)]
            .compactMap(\.self).joined(separator: " · ")
    }
}
