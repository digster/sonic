import SonicDirectory
import SonicLibrary
import SonicSpotify
import SwiftData
import SwiftUI

/// The review: every show on the left with the feed that was found for it, the
/// selected one's choices and saved episodes on the right, and what Import will do
/// along the bottom. It can be used while feeds are still being looked for.
struct SpotifyReviewPage: View {
    let session: SpotifyImport
    @State private var selection: String?
    @State private var onlyNeedsLook = false

    /// `selection` is the show to begin with; the first one by default.
    init(session: SpotifyImport, selection: String? = nil) {
        self.session = session
        _selection = State(initialValue: selection ?? session.shows.first?.id)
    }

    var body: some View {
        HSplitView {
            VStack(spacing: 0) {
                filter
                Divider()
                list
            }
            .frame(minWidth: 300, idealWidth: 360, maxWidth: 480, maxHeight: .infinity)
            detail
                .frame(minWidth: 400, maxWidth: .infinity, maxHeight: .infinity)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { ReviewFooter(session: session) }
    }

    private var filter: some View {
        let count = session.shows.count(where: \.needsLook)
        return Picker("Show", selection: $onlyNeedsLook) {
            Text("All").tag(false)
            Text(count == 0 ? "Needs a Look" : "Needs a Look (\(count))").tag(true)
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .padding(10)
    }

    private var list: some View {
        List(selection: $selection) {
            section("Shows you follow", session.shows.filter(\.isFollowed))
            section("Only episodes saved", session.shows.filter { !$0.isFollowed })
        }
        .overlay {
            if onlyNeedsLook && !session.shows.contains(where: isListed) {
                ContentUnavailableView(
                    session.unsettledCount == 0 ? "Nothing Needs a Look" : "Nothing So Far",
                    systemImage: "checkmark.circle"
                )
            }
        }
        // Space ticks and unticks the selected show, as in the system's own lists.
        .onKeyPress(.space) {
            guard let show = selected, show.isFollowed, show.feed != nil else { return .ignored }
            show.isIncluded.toggle()
            return .handled
        }
    }

    @ViewBuilder private func section(_ title: LocalizedStringKey, _ shows: [ImportShow]) -> some View {
        let listed = shows.filter(isListed)
        if !listed.isEmpty {
            Section(title) {
                ForEach(listed) { show in
                    ImportShowRow(show: show).tag(show.id)
                }
            }
        }
    }

    /// With "Needs a Look", a show stays while it is selected: settling it should
    /// not pull it from under the owner's hands.
    private func isListed(_ show: ImportShow) -> Bool {
        !onlyNeedsLook || show.needsLook || show.id == selection
    }

    private var selected: ImportShow? { session.shows.first { $0.id == selection } }

    @ViewBuilder private var detail: some View {
        if let selected {
            ImportShowDetail(session: session, show: selected)
                .id(selected.id)
        } else {
            ContentUnavailableView("Select a Show", systemImage: "sidebar.left")
        }
    }
}

/// One show in the list: whether to follow it, and how finding its feed went.
private struct ImportShowRow: View {
    let show: ImportShow

    var body: some View {
        @Bindable var show = show
        HStack(spacing: 10) {
            Toggle("Follow \(show.show.name)", isOn: show.feed == nil ? .constant(false) : $show.isIncluded)
                .toggleStyle(.checkbox)
                .labelsHidden()
                .disabled(show.feed == nil)
                // A show that is not followed has nothing to tick, but keeps the column.
                .opacity(show.isFollowed ? 1 : 0)
                .allowsHitTesting(show.isFollowed)
                .accessibilityHidden(!show.isFollowed)
            Artwork(address: show.feed?.artworkURL, title: show.show.name, size: ArtworkSize.sheetRow)
            VStack(alignment: .leading, spacing: 1) {
                Text(show.show.name)
                    .lineLimit(1)
                Text(SpotifyText.status(of: show))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            if !show.episodes.isEmpty && show.isSettled {
                Text("\(show.episodes.count(where: { $0.match != nil }))/\(show.episodes.count)")
                    .font(.callout.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .help("Saved episodes found in its feed")
                    .accessibilityLabel(
                        "\(show.episodes.count(where: { $0.match != nil })) of \(show.episodes.count) saved episodes found"
                    )
            }
            indicator
                .frame(width: 16)
        }
        .padding(.vertical, 3)
    }

    @ViewBuilder private var indicator: some View {
        if !show.isSettled {
            if show.search == .waiting {
                Image(systemName: "clock")
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            } else {
                ProgressView().controlSize(.mini)
            }
        } else if show.needsLook {
            Image(systemName: "exclamationmark.circle.fill")
                .foregroundStyle(.orange)
                .accessibilityLabel("Needs a look")
        }
    }
}

/// The selected show: which feed it is, other results to pick from, a field to
/// look further, and its saved episodes.
private struct ImportShowDetail: View {
    /// Results shown before "Show All".
    private static let shortList = 5

    let session: SpotifyImport
    let show: ImportShow
    @Query private var library: [Show]
    @State private var input = ""
    @State private var problem: String?
    @State private var isLooking = false
    @State private var showsAll = false

    var body: some View {
        Form {
            Section {
                header
            }
            Section {
                if let feed = show.feed, feed.source == .pasted {
                    FeedChoiceRow(
                        title: feed.title ?? feed.url, detail: feed.url, artworkURL: feed.artworkURL, isChosen: true,
                        isInLibrary: isInLibrary(feed.url)
                    ) {}
                }
                ForEach(listedCandidates) { candidate in
                    let result = candidate.result
                    FeedChoiceRow(
                        title: result.title ?? result.feedURL, detail: Self.detail(result),
                        artworkURL: result.artworkURL,
                        isChosen: show.feed?.source != .pasted && show.feed?.url == result.feedURL,
                        isInLibrary: isInLibrary(result.feedURL)
                    ) {
                        session.choose(candidate, for: show)
                    }
                }
                if show.candidates.count > listedCandidates.count {
                    Button("Show All \(show.candidates.count) Results") { showsAll = true }
                        .buttonStyle(.themedLink)
                }
                FeedChoiceRow(
                    title: "None of these", detail: show.isFollowed ? "Leave the show out" : "Leave its episodes out",
                    artworkURL: nil, isChosen: show.choice == .noneWanted, isInLibrary: false, showsArtwork: false
                ) {
                    session.chooseNone(for: show)
                }
            } header: {
                Text("Its feed")
            } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        TextField(
                            "Look further", text: $input,
                            prompt: Text("Search again, or paste a feed address")
                        )
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                        .onSubmit(look)
                        .onChange(of: input) { problem = nil }
                        if isLooking { ProgressView().controlSize(.small) }
                        Button("Find", action: look)
                            .disabled(isLooking || input.allSatisfy(\.isWhitespace))
                    }
                    if let message = problem ?? searchFailure {
                        Label(message, systemImage: "exclamationmark.triangle")
                            .font(.callout)
                            .foregroundStyle(.red)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            if !show.episodes.isEmpty {
                Section("Episodes you saved") {
                    ForEach(show.episodes) { ImportEpisodeRow(entry: $0) }
                }
            }
        }
        .formStyle(.grouped)
    }

    private var header: some View {
        HStack(spacing: 14) {
            Artwork(address: show.feed?.artworkURL, title: show.show.name, size: 88)
            VStack(alignment: .leading, spacing: 3) {
                Text(show.show.name)
                    .font(.title2.weight(.semibold))
                    .textSelection(.enabled)
                HStack(spacing: 8) {
                    if let publisher = show.show.publisher {
                        Text("By \(publisher)").foregroundStyle(.secondary)
                    }
                    if let page = show.show.url.flatMap(URL.init(string:)) {
                        Link("Open on Spotify", destination: page)
                            .buttonStyle(.themedLink)
                    }
                }
            }
        }
        .padding(.vertical, 2)
    }

    /// The best few, and the chosen one wherever it ranks.
    private var listedCandidates: [ShowCandidate] {
        guard !showsAll else { return show.candidates }
        let short = show.candidates.prefix(Self.shortList)
        let chosen = show.candidates.dropFirst(Self.shortList).filter { $0.result.feedURL == show.feed?.url }
        return short + chosen
    }

    private var searchFailure: String? {
        if case .failed(let reason) = show.search { reason } else { nil }
    }

    private func isInLibrary(_ feedURL: String) -> Bool { library.contains { $0.feedURL == feedURL } }

    private static func detail(_ show: DirectoryShow) -> String {
        let count = show.episodeCount.map { SpotifyText.episodes(Int(clamping: $0)) }
        let parts = [show.author, show.genre, count].compactMap(\.self)
        return parts.isEmpty ? show.feedURL : parts.joined(separator: " · ")
    }

    private func look() {
        guard !isLooking, !input.allSatisfy(\.isWhitespace) else { return }
        isLooking = true
        problem = nil
        Task {
            problem = await session.find(input, for: show)
            isLooking = false
            if problem == nil && show.feed?.source == .pasted { input = "" }
        }
    }
}

/// One thing a show can be followed by, or none: a radio button's row.
private struct FeedChoiceRow: View {
    let title: String
    let detail: String
    let artworkURL: String?
    let isChosen: Bool
    let isInLibrary: Bool
    var showsArtwork = true
    let choose: () -> Void

    var body: some View {
        Button(action: choose) {
            HStack(spacing: 10) {
                Image(systemName: isChosen ? "largecircle.fill.circle" : "circle")
                    .foregroundStyle(isChosen ? AnyShapeStyle(.tint) : AnyShapeStyle(.tertiary))
                    .accessibilityHidden(true)
                if showsArtwork {
                    Artwork(address: artworkURL, title: title, size: ArtworkSize.sheetRow)
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .lineLimit(2)
                    Text(detail)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                if isInLibrary {
                    Label("Following", systemImage: "checkmark")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .help("In your library")
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }
}

/// One saved episode: whether it goes into the playlist, and what the feed calls it.
private struct ImportEpisodeRow: View {
    let entry: ImportEpisode

    var body: some View {
        @Bindable var entry = entry
        HStack(spacing: 10) {
            Toggle("Add \(entry.episode.name)", isOn: entry.match == nil ? .constant(false) : $entry.isIncluded)
                .toggleStyle(.checkbox)
                .labelsHidden()
                .disabled(entry.match == nil)
            VStack(alignment: .leading, spacing: 1) {
                Text(entry.episode.name)
                    .lineLimit(2)
                Text(detail)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            if entry.status == .waiting { ProgressView().controlSize(.mini) }
        }
    }

    private var detail: String {
        let day = entry.episode.releaseDate.map(SpotifyText.day)
        let state: String? =
            switch entry.status {
            case .waiting: "Looking for it…"
            case .matched(let match): match.hasSameTitle ? nil : match.details.title.map { "In the feed: “\($0)”" }
            case .unmatched(let reason): SpotifyText.reason(reason)
            }
        return [day, state].compactMap(\.self).joined(separator: " · ")
    }
}

/// How far finding has got, or what Import will do; the playlist's name; Import.
private struct ReviewFooter: View {
    @Environment(AppModel.self) private var model
    let session: SpotifyImport

    var body: some View {
        @Bindable var session = session
        let unsettled = session.unsettledCount
        let failed = session.failedSearches.count
        ImportFooter {
            Button("Cancel") { model.spotify.startOver() }
            if unsettled > 0 {
                ProgressView(value: Double(session.shows.count - unsettled), total: Double(session.shows.count))
                    .frame(width: 120)
                Text("Finding feeds, \(unsettled) to go")
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .help("The podcast directory allows about 20 searches a minute. You can review meanwhile.")
            } else if failed > 0 {
                Label(
                    failed == 1 ? "1 show could not be searched for" : "\(failed) shows could not be searched for",
                    systemImage: "exclamationmark.triangle")
                Button("Search Again") { session.searchFailedAgain() }
            } else {
                Text(SpotifyText.plan(shows: session.showsToFollow.count, episodes: session.episodesToAdd.count))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 12)
            if !session.episodesToAdd.isEmpty {
                TextField("Playlist", text: $session.playlistName, prompt: Text("Playlist name"))
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 180)
                    .labelsHidden()
                    .help("The name of the playlist your saved episodes go into")
            }
            Button("Import") {
                Task {
                    await session.importSelection()
                    model.tellSpotify()
                }
            }
            .buttonStyle(.borderedProminent)
            .disabled(!session.canImport)
        }
    }
}
