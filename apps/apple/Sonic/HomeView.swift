import SonicLibrary
import SonicModel
import SwiftData
import SwiftUI

/// Home, as on the phone: "Continue listening" as a flat list, then "New from
/// your shows", one row per show that opens to list its recent episodes.
struct HomeView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.openSettings) private var openSettings
    @Environment(\.openWindow) private var openWindow
    @Query private var recent: [Episode]
    @Query private var inProgress: [ListeningProgress]
    @Query private var shows: [Show]

    init() {
        _recent = Query(Episode.recent(since: Self.windowStart()))
        _inProgress = Query(ListeningProgress.inProgress())
    }

    /// The start of Home's 30-day window, at the hour, so the query stays the
    /// same while the window is drawn again and again within the hour.
    static func windowStart(now: Instant = .now()) -> Int64 {
        let hour: Int64 = 3_600_000
        let start = Episode.recentWindowStart(now: now)
        return start - start % hour
    }

    var body: some View {
        let groups = ShowGroups.group(recent)
        let rows = HomeRows(continuing: inProgress.compactMap(\.episode), groups: groups, open: model.openGroups)
        List {
            if let message = SyncText.attention(model.sync) {
                SyncNotice(message: message)
            }
            if !rows.continuing.isEmpty {
                Section("Continue listening") {
                    ForEach(rows.continuing) { row($0) }
                }
            }
            if !rows.new.isEmpty {
                Section("New from your shows") {
                    ForEach(rows.new) { row($0) }
                }
            }
        }
        .overlay {
            if rows.continuing.isEmpty && rows.new.isEmpty {
                emptyState
            }
        }
        .navigationTitle("Home")
    }

    @ViewBuilder
    private func row(_ row: HomeRow) -> some View {
        switch row {
        case .continuing(let episode):
            NavigationLink(value: Route.episode(showID: episode.showID, guid: episode.guid)) {
                EpisodeListRow(episode: episode, showsArtwork: true)
            }
        case .group(let group, let expanded):
            ShowGroupHeader(group: group, expanded: expanded) { toggle(group.showID) }
        case .episode(let episode):
            NavigationLink(value: Route.episode(showID: episode.showID, guid: episode.guid)) {
                EpisodeListRow(episode: episode)
                    .padding(.leading, ShowGroupHeader.artworkSize + 12)
            }
        case .allEpisodes(let showID):
            NavigationLink(value: Route.show(showID)) {
                Text("All episodes")
                    .foregroundStyle(.tint)
                    .padding(.leading, ShowGroupHeader.artworkSize + 12)
            }
        }
    }

    private func toggle(_ showID: String) {
        withAnimation(reduceMotion ? nil : .snappy(duration: 0.2)) {
            if model.openGroups.contains(showID) {
                model.openGroups.remove(showID)
            } else {
                model.openGroups.insert(showID)
            }
        }
    }

    @ViewBuilder private var emptyState: some View {
        if shows.isEmpty {
            ContentUnavailableView {
                Label("Follow your first show", systemImage: "dot.radiowaves.left.and.right")
            } description: {
                Text(
                    "Bring your shows over from Spotify, import the OPML list another app exported, paste a show's feed address, or take your library from another device through Google Drive."
                )
            } actions: {
                Grid {
                    GridRow {
                        Button("Follow a Show…") { model.isFollowSheetShown = true }
                            .buttonStyle(.borderedProminent)
                        Button("Import from Spotify…") { openWindow(id: SpotifyImportModel.window) }
                    }
                    GridRow {
                        Button("Import OPML…") { model.chooseFile(for: .opml) }
                        if model.sync.state.folderID == nil {
                            Button("Connect Google Drive…") {
                                model.settingsTab = .drive
                                openSettings()
                            }
                        }
                    }
                }
                .fixedSize()
            }
        } else {
            ContentUnavailableView(
                "No new episodes", systemImage: "checkmark.circle",
                description: Text("Nothing came out from your shows in the last 30 days."))
        }
    }
}

/// One row of Home's list.
enum HomeRow: Identifiable {
    case continuing(Episode)
    case group(ShowGroup<Episode>, expanded: Bool)
    case episode(Episode)
    case allEpisodes(showID: String)

    /// Unique across both sections. `List` tells rows apart by id even across
    /// sections, and an episode in progress is often also new from its show:
    /// with the episode's own identity in both places, the list drew one row's
    /// content in the other's place.
    var id: String {
        switch self {
        case .continuing(let episode): "continue|\(episode.showID)|\(episode.guid)"
        case .group(let group, _): "group|\(group.showID)"
        case .episode(let episode): "episode|\(episode.showID)|\(episode.guid)"
        case .allEpisodes(let showID): "all|\(showID)"
        }
    }
}

/// Home's rows, worked out from what the queries found and which groups are open.
struct HomeRows {
    /// "Continue listening": a flat list.
    let continuing: [HomeRow]
    /// "New from your shows": each show's row, then, when it is open, its
    /// episodes (up to `ShowGroups.episodeLimit`) and "All episodes".
    let new: [HomeRow]

    init(continuing episodes: [Episode], groups: [ShowGroup<Episode>], open: Set<String>) {
        continuing = episodes.map(HomeRow.continuing)
        new = groups.flatMap { group -> [HomeRow] in
            let expanded = open.contains(group.showID)
            guard expanded else { return [.group(group, expanded: false)] }
            return [.group(group, expanded: true)]
                + group.episodes.prefix(ShowGroups.episodeLimit).map(HomeRow.episode)
                + [.allEpisodes(showID: group.showID)]
        }
    }
}

/// A show's row under "New from your shows": artwork, name, how many episodes
/// are unplayed and when the newest came out, and a chevron at the end that
/// turns when the group opens. The whole row is one button; VoiceOver hears
/// "Expanded" or "Collapsed" with it.
struct ShowGroupHeader: View {
    static let artworkSize: CGFloat = 40

    let group: ShowGroup<Episode>
    let expanded: Bool
    let toggle: () -> Void

    var body: some View {
        let show = group.episodes.first?.show
        Button(action: toggle) {
            HStack(spacing: 12) {
                Artwork(address: show?.imageURL, title: show?.title, size: Self.artworkSize)
                VStack(alignment: .leading, spacing: 2) {
                    Text(show?.title ?? "Untitled show")
                        .font(.headline)
                        .lineLimit(2)
                    Text(summary)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.down")
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .rotationEffect(.degrees(expanded ? 180 : 0))
            }
            .contentShape(.rect)
            .padding(.vertical, 4)
        }
        .buttonStyle(.plain)
        .accessibilityValue(expanded ? Text("Expanded") : Text("Collapsed"))
        .accessibilityHint(expanded ? Text("Hides its episodes") : Text("Shows its episodes"))
    }

    /// "3 unplayed · 19 Dec", or the number of episodes when all were started.
    private var summary: String {
        let count =
            group.unplayed > 0
            ? "\(group.unplayed) unplayed"
            : (group.episodes.count == 1 ? "1 episode" : "\(group.episodes.count) episodes")
        return [count, Formatting.date(group.latestAt)].compactMap(\.self).joined(separator: " · ")
    }
}
