import SonicLibrary
import SonicModel
import SwiftData
import SwiftUI

/// A show's page: its artwork, name, author and description, its actions, and
/// every episode Sonic has seen from it, newest first. Beside their heading, a
/// field searches them by title and a menu narrows them.
struct ShowView: View {
    @Environment(AppModel.self) private var model
    @Query private var matches: [Show]
    @Query private var episodes: [Episode]
    @Query private var saved: [SavedEpisode]
    @Query private var downloads: [Download]
    @State private var search = ""
    @State private var filter = EpisodeFilter()

    init(showID: String) {
        _matches = Query(Show.withID(showID))
        _episodes = Query(Episode.ofShow(showID))
        _saved = Query(SavedEpisode.ofShow(showID))
        _downloads = Query(Download.doneOfShow(showID))
    }

    /// The episodes that the field and the filter leave.
    private var shown: [Episode] {
        let terms = SearchTerms(search)
        guard !terms.isEmpty || !filter.isEmpty else { return episodes }
        let (saved, downloaded) = (Set(saved.map(\.ref)), Set(downloads.map(\.ref)))
        return episodes.filter { episode in
            filter.allows(
                EpisodeFacts(
                    positionSec: episode.progress?.positionSec, durationSec: episode.durationSec,
                    played: episode.progress?.played, isDownloaded: downloaded.contains(episode.ref),
                    isSaved: saved.contains(episode.ref))) && terms.matches(episode.title)
        }
    }

    var body: some View {
        let _ = BodyRuns.count(Self.self)
        if let show = matches.first {
            let shown = shown
            List {
                Section {
                    ShowHeader(show: show, episodeCount: episodes.count)
                        .listRowSeparator(.hidden)
                }
                Section {
                    ForEach(shown) { episode in
                        NavigationLink(value: Route.episode(showID: episode.showID, guid: episode.guid)) {
                            EpisodeListRow(episode: episode)
                        }
                    }
                    if shown.isEmpty, !episodes.isEmpty {
                        Text("No episode of this show matches.")
                            .foregroundStyle(.secondary)
                    }
                } header: {
                    HStack(spacing: 12) {
                        Text(shown.count == episodes.count ? "Episodes" : PlaylistText.count(shown.count))
                        Spacer()
                        EpisodeFilterMenu(filter: $filter)
                        PageSearchField(prompt: "Search Episodes", text: $search)
                    }
                    .textCase(nil)
                }
            }
            .navigationTitle(show.title ?? "Show")
            .toolbar {
                ToolbarItem {
                    Menu("Show Actions", systemImage: "ellipsis.circle") {
                        ShowActions(show: show)
                    }
                    .help("Show actions")
                }
            }
        } else {
            ContentUnavailableView(
                "Not followed", systemImage: "dot.radiowaves.left.and.right",
                description: Text("This show is no longer in your library."))
        }
    }
}

/// The top of a show's page.
private struct ShowHeader: View {
    @Environment(AppModel.self) private var model
    @Query private var credits: [FeedCredits]
    let show: Show
    let episodeCount: Int
    @State private var summaryExpanded = false
    @State private var summary: AttributedString?

    init(show: Show, episodeCount: Int) {
        self.show = show
        self.episodeCount = episodeCount
        _credits = Query(FeedCredits.ofShow(show.showID))
    }

    var body: some View {
        let credits = credits.first?.credits ?? .none
        HStack(alignment: .top, spacing: 20) {
            Artwork(address: show.imageURL, title: show.title, size: ArtworkSize.page)
            VStack(alignment: .leading, spacing: 8) {
                Text(show.title ?? show.feedURL)
                    .font(.largeTitle.weight(.bold))
                    .lineLimit(3)
                    .textSelection(.enabled)
                Text(byline)
                    .foregroundStyle(.secondary)
                if let error = show.refreshError {
                    Label("The last check failed: \(error)", systemImage: "exclamationmark.triangle")
                        .font(.callout)
                        .foregroundStyle(.orange)
                }
                if let summary, !summary.characters.isEmpty {
                    Text(summary)
                        .lineLimit(summaryExpanded ? nil : 3)
                        .textSelection(.enabled)
                    Button(summaryExpanded ? "Less" : "More") { summaryExpanded.toggle() }
                        .buttonStyle(.themedLink)
                }
                if !credits.people.isEmpty { PeopleRow(people: credits.people) }
                HStack {
                    Button("Settings…") { model.askForSettings(of: show) }
                        .help("This show’s own speed, skips and downloads")
                    Button("Unfollow…", role: .destructive) { model.askToUnfollow(show) }
                    if model.refreshingShows.contains(show.showID) {
                        ProgressView().controlSize(.small)
                    } else {
                        Button("Check for New Episodes") {
                            let id = show.showID
                            Task { await model.refresh(id) }
                        }
                    }
                }
                .padding(.top, 4)
                if !credits.funding.isEmpty || !credits.recommended.isEmpty {
                    HStack {
                        SupportButton(funding: credits.funding)
                        if !credits.recommended.isEmpty {
                            let count = credits.recommended.count
                            Button(count == 1 ? "Recommends 1 Show" : "Recommends \(count) Shows") {
                                model.open(.recommended(showID: show.showID))
                            }
                        }
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 8)
        .task(id: show.summary) {
            summary = show.summary.map { ShowNotes.attributed($0) }
        }
    }

    /// "Wren Audio · 42 episodes · checked 2 hours ago".
    private var byline: String {
        let count = episodeCount == 1 ? "1 episode" : "\(episodeCount) episodes"
        let checked = show.lastRefreshAt.map {
            "checked " + Instant(millisecondsSinceEpoch: $0).date.formatted(.relative(presentation: .named))
        }
        return [show.author, count, checked].compactMap(\.self).joined(separator: " · ")
    }
}
