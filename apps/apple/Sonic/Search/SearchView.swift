import Combine
import SonicDirectory
import SonicLibrary
import SwiftData
import SwiftUI

/// Search's results page, in the detail pane while the toolbar's search field
/// holds anything. Words look through the library and the directory
/// (`LibraryResults`); a pasted link leads to the show it points at, a feed address
/// to follow, or why it leads nowhere.
struct SearchView: View {
    @Environment(AppModel.self) private var model
    @Query private var shows: [Show]

    var body: some View {
        content
            // Saved here or by sync, played or downloaded: what was found may not be so any more.
            .onReceive(
                NotificationCenter.default.publisher(for: ModelContext.didSave)
                    .debounce(for: .milliseconds(300), scheduler: DispatchQueue.main)
            ) { _ in model.search.lookInLibrary() }
            .navigationTitle("Search")
            .toolbar {
                if model.search.isRefreshing {
                    ToolbarItem {
                        ProgressView()
                            .controlSize(.small)
                            .accessibilityLabel("Searching")
                    }
                }
            }
    }

    @ViewBuilder private var content: some View {
        if let library = model.search.library {
            LibraryResults(found: library)
        } else {
            switch model.search.phase {
            case .idle: Color.clear
            case .searching: SearchingView()
            case .failed(let message): SearchFailedView(message: message)
            case .found(let outcome): found(outcome)
            }
        }
    }

    @ViewBuilder private func found(_ outcome: SearchOutcome) -> some View {
        switch outcome {
        case .nothing:
            ContentUnavailableView(
                "Search for Shows", systemImage: "magnifyingglass",
                description: Text(
                    "Type a show’s name, or paste a feed address or a link to a show on Apple Podcasts or Spotify."))
        case .shows(let found, let origin) where found.isEmpty:
            noShows(origin)
        case .shows(let found, let origin):
            ResultsList(shows: found, origin: origin, followed: followed)
        case .feed(let url):
            FeedAddressResult(url: url, followedID: followed.showID(forFeed: url))
        case .unusable(let reason):
            ContentUnavailableView {
                Label("Sonic Can’t Use This", systemImage: "link")
            } description: {
                Text(reason)
            }
        }
    }

    @ViewBuilder private func noShows(_ origin: SearchOutcome.Origin) -> some View {
        switch origin {
        case .search(let terms):
            ContentUnavailableView.search(text: terms)
        case .spotify(let name):
            ContentUnavailableView {
                Label("“\(name.title)” Isn’t in the Directory", systemImage: "magnifyingglass")
            } description: {
                Text(
                    "Spotify doesn’t share feeds, so Sonic looks the show up by name. Some shows are only on Spotify. "
                        + "If you know the show’s feed address, paste it here.")
            }
        case .appleLink:
            ContentUnavailableView.search
        }
    }

    /// Which results are already in the library.
    private var followed: FollowedShows {
        FollowedShows(
            library: shows.map { ($0.feedURL, $0.showID) }, followedFromSearch: model.search.followedFeeds)
    }
}

struct SearchingView: View {
    var body: some View {
        ProgressView("Searching…")
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct SearchFailedView: View {
    @Environment(AppModel.self) private var model
    let message: String

    var body: some View {
        ContentUnavailableView {
            Label("Search Didn’t Work", systemImage: "exclamationmark.magnifyingglass")
        } description: {
            Text(message)
        } actions: {
            Button("Try Again") { model.search.retry() }
        }
    }
}

/// The shows found, under a line saying where they came from when that helps.
private struct ResultsList: View {
    let shows: [DirectoryShow]
    let origin: SearchOutcome.Origin
    let followed: FollowedShows

    var body: some View {
        List {
            Section {
                ForEach(shows) { show in
                    let followedID = followed.showID(forFeed: show.feedURL)
                    NavigationLink(value: route(show, followedID: followedID)) {
                        DirectoryShowRow(show: show, followedID: followedID)
                    }
                }
            } header: {
                if let note {
                    Text(note)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .textCase(nil)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.bottom, 4)
                }
            }
        }
    }

    /// A followed show opens its own page; any other its preview.
    private func route(_ show: DirectoryShow, followedID: String?) -> Route {
        followedID.map(Route.show) ?? .preview(ShowPreviewRequest(feedURL: show.feedURL, listing: show))
    }

    private var note: String? {
        switch origin {
        case .search: nil
        case .appleLink: "The show your Apple Podcasts link points to."
        case .spotify(let name):
            "Spotify doesn’t share feeds, so these are the directory’s shows named “\(name.title)”"
                + (name.publisher.map { ". On Spotify it’s by \($0)." } ?? ".")
        }
    }
}

/// One show from the directory: artwork, name, author, and Follow.
struct DirectoryShowRow: View {
    let show: DirectoryShow
    let followedID: String?

    var body: some View {
        HStack(spacing: 12) {
            Artwork(address: show.artworkURL, title: show.title, size: ArtworkSize.result)
            VStack(alignment: .leading, spacing: 2) {
                Text(show.title ?? show.feedURL)
                    .font(.headline)
                    .lineLimit(2)
                if let author = show.author {
                    Text(author)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                if let details {
                    Text(details)
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
            }
            // The separator starts under the name in every row; left alone, SwiftUI
            // lines it up with the last text in the row once it reads "Following".
            .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
            Spacer(minLength: 8)
            FollowButton(feedURL: show.feedURL, followedID: followedID)
        }
        .padding(.vertical, 4)
    }

    /// "History · 42 episodes".
    private var details: String? {
        let count = show.episodeCount.map { $0 == 1 ? "1 episode" : "\($0) episodes" }
        let parts = [show.genre, count].compactMap(\.self)
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

/// Follow, a spinner while following, or Following once the show is in the library.
struct FollowButton: View {
    @Environment(AppModel.self) private var model
    let feedURL: String
    let followedID: String?
    var prominent = false

    var body: some View {
        if followedID != nil {
            Label("Following", systemImage: "checkmark")
                .foregroundStyle(.secondary)
                .help("In your library")
        } else if model.search.following.contains(feedURL) {
            ProgressView()
                .controlSize(.small)
                .accessibilityLabel("Following")
        } else if prominent {
            Button("Follow") { follow() }
                .buttonStyle(.borderedProminent)
        } else {
            Button("Follow") { follow() }
                .buttonStyle(.bordered)
        }
    }

    private func follow() {
        let feed = feedURL
        model.search.remember()
        Task { await model.followFound(feed) }
    }
}

/// A pasted feed address: follow it as it is, or look at it first.
private struct FeedAddressResult: View {
    @Environment(AppModel.self) private var model
    let url: String
    let followedID: String?

    var body: some View {
        List {
            Section {
                HStack(spacing: 12) {
                    Image(systemName: "dot.radiowaves.up.forward")
                        .font(.title2)
                        .foregroundStyle(.tint)
                        .frame(width: 52, height: 52)
                        .background(.quaternary, in: .rect(cornerRadius: 6))
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Feed address")
                            .font(.headline)
                        Text(verbatim: url)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                            .truncationMode(.middle)
                            .textSelection(.enabled)
                    }
                    Spacer(minLength: 8)
                    // A button, not a NavigationLink: a link in a list row ignores the button style.
                    Button(followedID == nil ? "Preview" : "Open Show") {
                        model.open(followedID.map(Route.show) ?? .preview(.init(feedURL: url, listing: nil)))
                    }
                    .buttonStyle(.bordered)
                    FollowButton(feedURL: url, followedID: followedID)
                }
                .padding(.vertical, 4)
            }
        }
    }
}
