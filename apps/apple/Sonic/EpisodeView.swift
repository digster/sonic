import SonicLibrary
import SonicModel
import SwiftData
import SwiftUI

/// An episode's page: artwork, show, title, date, length and state, its actions
/// (play or resume, save, download, and a menu with all the others), its summary,
/// bookmarks and chapters, then its show notes with working links and timestamps
/// that play from that moment.
///
/// An episode of a show that is not followed (saved, or in a playlist) shows
/// the details cached with it, and offers to follow the show, whose feed has
/// the rest.
struct EpisodeView: View {
    @Environment(AppModel.self) private var model
    private let ref: EpisodeRef
    private var lookup: EpisodeLookup
    @Query private var chapterSets: [ChapterSet]
    /// What Sonic made of the episode: its chapters stand in for the publisher's.
    @Query private var digests: [DigestRecord]
    /// The feed's credits of the episode, and of its show.
    @Query private var creditRows: [FeedCredits]
    /// What came of saving it on Spotify too, once that was tried.
    @Query private var spotifySaves: [SpotifySave]
    /// The show notes, once read; nil until then.
    @State private var notes: [NoteBlock]?

    init(showID: String, guid: String) {
        ref = EpisodeRef(showID: showID, guid: guid)
        lookup = EpisodeLookup([ref])
        _chapterSets = Query(ChapterSet.withKey(showID: showID, guid: guid))
        _digests = Query(DigestRecord.withKey(ref))
        _spotifySaves = Query(SpotifySave.withKey(ref))
        _creditRows = Query(FeedCredits.ofEpisode(EpisodeRef(showID: showID, guid: guid)))
    }

    var body: some View {
        let index = lookup.index
        if let summary = index.summary(ref) {
            let episode = index.episode(ref)
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    header(summary, episode)
                    actions(summary, isSaved: index.isSaved(ref))
                    let credits = creditRows.credits(of: ref)
                    if !credits.people.isEmpty { PeopleRow(people: credits.people) }
                    if !credits.funding.isEmpty { SupportButton(funding: credits.funding).controlSize(.large) }
                    SummarySection(ref: ref, hasAudio: summary.hasAudio)
                    EpisodeBookmarks(ref: ref)
                    let chapters = chapters(playedSec: episode?.progress?.durationSec)
                    if !chapters.isEmpty {
                        ChapterList(
                            ref: ref, chapters: chapters,
                            skipRules: index.episode(ref)?.show.map { ShowSettings($0).skipChapters })
                    }
                    Divider()
                    if episode == nil {
                        NotesUnavailable(episode: summary)
                    } else if let notes, !notes.isEmpty {
                        NotesText(blocks: notes) { model.play(ref, from: Double($0)) }
                    } else if notes != nil || episode?.showNotes == nil {
                        Text("No show notes.")
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: 760, alignment: .leading)
                .padding(24)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .navigationTitle(summary.title ?? "Episode")
            .task(id: episode?.showNotes) {
                let limit = episode?.progress?.durationSec ?? summary.durationSec ?? .max
                notes = episode?.showNotes.map { ShowNotes.blocks($0, timestampsUpTo: limit) }
            }
            .task(id: episode?.chaptersURL) {
                guard let episode else { return }
                _ = await model.library.ensureChapters(of: ref, from: episode.chaptersURL)
            }
        } else {
            ContentUnavailableView(
                "Episode not found", systemImage: "questionmark.circle",
                description: Text("It is no longer in your library."))
        }
    }

    /// The publisher's, else those Sonic made, unless the audio played here is another.
    private func chapters(playedSec: Int64?) -> [Chapter] {
        if let publishers = chapterSets.first?.chapters, !publishers.isEmpty { return publishers }
        guard let digest = digests.first?.digest, playedSec.map({ digest.fits(durationMs: $0 * 1000) }) ?? true
        else { return [] }
        return digest.chapters
    }

    private func header(_ summary: EpisodeSummary, _ episode: Episode?) -> some View {
        HStack(alignment: .top, spacing: 20) {
            Artwork(address: summary.artworkURL, title: summary.showTitle, size: ArtworkSize.page)
            VStack(alignment: .leading, spacing: 8) {
                if let route = summary.showRoute {
                    NavigationLink(value: route) {
                        Text(summary.showTitle ?? summary.feedURL ?? "Show")
                    }
                    .buttonStyle(.themedLink)
                } else if let show = summary.showTitle {
                    // No page to open: the show is not in the library, and its feed is not known.
                    Text(show)
                        .foregroundStyle(.secondary)
                }
                Text(summary.title ?? "Untitled episode")
                    .font(.title.weight(.bold))
                    .textSelection(.enabled)
                HStack(spacing: 6) {
                    EpisodeStateMark(state: summary.state)
                    Text(details(summary, episode))
                        .foregroundStyle(.secondary)
                }
                if episode?.inFeed == false {
                    Label("No longer in the show's feed", systemImage: "info.circle")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                if let link = episode?.link, ShowNotes.isWebOrMail(link), let url = URL(string: link) {
                    Link(destination: url) {
                        Label("Open Episode Page", systemImage: "safari")
                    }
                    .buttonStyle(.themedLink)
                    .padding(.top, 4)
                }
            }
            Spacer(minLength: 0)
        }
    }

    /// What is done to most episodes as buttons; everything else in the menu after them.
    private func actions(_ episode: EpisodeSummary, isSaved: Bool) -> some View {
        let playing = model.isPlaying(ref)
        return HStack(spacing: 10) {
            Button {
                model.playOrPause(ref)
            } label: {
                Label(
                    playing ? "Pause" : (episode.state.isStarted ? "Resume" : "Play"),
                    systemImage: playing ? "pause.fill" : "play.fill")
            }
            .buttonStyle(.borderedProminent)
            .disabled(!episode.hasAudio)
            Button(isSaved ? "Saved" : "Save", systemImage: isSaved ? "bookmark.fill" : "bookmark") {
                model.setSaved(ref, !isSaved)
            }
            .help(isSaved ? SpotifySavesText.saved(spotifySaves.first) : "Keep this episode in Saved")
            DownloadButton(ref: ref)
                .disabled(!episode.hasAudio)
            Menu {
                EpisodeMenu(episode: episode, isOnPage: true)
            } label: {
                // The dots alone are flat, and would make a lower button than the words beside it.
                Label("More", systemImage: "ellipsis")
                    .labelStyle(.iconOnly)
                    .frame(height: 16)
            }
            .menuStyle(.button)
            .buttonStyle(.bordered)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("More actions for this episode")
        }
        .controlSize(.large)
    }

    /// "S2 E5 · Trailer · 18 Dec 2026 · 52 min", leaving out what the feed does not say.
    private func details(_ summary: EpisodeSummary, _ episode: Episode?) -> String {
        let number: String? =
            switch (episode?.seasonNumber, episode?.episodeNumber) {
            case (let season?, let number?): "S\(season) E\(number)"
            case (nil, let number?): "Episode \(number)"
            default: nil
            }
        let kind = episode?.episodeType.flatMap { $0 == "full" ? nil : $0.capitalized }
        let length: String? =
            if case .inProgress(let position, let duration) = summary.state {
                Formatting.remaining(positionSec: position, durationSec: duration)
            } else {
                Formatting.duration(summary.durationSec)
            }
        return [number, kind, Formatting.date(summary.publishedAt), length].compactMap(\.self)
            .joined(separator: " · ")
    }
}

/// In place of the show notes of an episode the library does not have: why, and
/// how to get them.
private struct NotesUnavailable: View {
    let episode: EpisodeSummary

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if episode.isFollowed {
                Text("This episode is no longer in the show's feed, so it has no show notes here.")
                    .foregroundStyle(.secondary)
            } else if let feedURL = episode.feedURL {
                Text(
                    episode.hasAudio
                        ? "You don't follow this show. Follow it for its artwork, show notes and other episodes."
                        : "You don't follow this show. Follow it to play this episode."
                )
                .foregroundStyle(.secondary)
                FollowButton(feedURL: feedURL, followedID: nil)
            } else {
                Text("You don't follow this show, so there are no show notes here.")
                    .foregroundStyle(.secondary)
            }
        }
    }
}

/// An episode's chapters: each plays the episode from its start, and has a button
/// that has its like always skipped. A long list shows its first `collapsedCount`
/// until asked, so the show notes stay near.
private struct ChapterList: View {
    @Environment(AppModel.self) private var model
    @State private var showsAll = false
    let ref: EpisodeRef
    let chapters: [Chapter]
    /// The words by which the show skips chapters; nil when it is not followed.
    let skipRules: [String]?

    private static let collapsedCount = 8

    var body: some View {
        let current = model.player.episode?.ref == ref ? model.player.chapterIndex : nil
        let skips = ChapterSkips(rules: skipRules ?? [], chapters: chapters)
        let collapses = chapters.count > Self.collapsedCount + 2
        let shown = collapses && !showsAll ? Array(chapters.prefix(Self.collapsedCount)) : chapters
        VStack(alignment: .leading, spacing: 6) {
            Text("Chapters")
                .font(.headline)
            ForEach(Array(shown.enumerated()), id: \.offset) { index, chapter in
                let isSkipped = skips.range(at: chapter.startMs) != nil
                HStack(spacing: 12) {
                    Button {
                        model.play(ref, from: chapter.start)
                    } label: {
                        HStack(spacing: 12) {
                            Text(Formatting.clock(chapter.start))
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                                .frame(minWidth: 52, alignment: .trailing)
                            Text(chapter.title ?? "Chapter \(index + 1)")
                                .fontWeight(index == current ? .semibold : .regular)
                                .foregroundStyle(isSkipped ? .secondary : .primary)
                            if isSkipped {
                                Text("Skipped")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            if index == current {
                                Image(systemName: "speaker.wave.2.fill")
                                    .foregroundStyle(.tint)
                                    .accessibilityLabel("Playing")
                            }
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .help("Play from \(Formatting.clock(chapter.start))")
                    if let title = chapter.title, let skipRules {
                        SkipChapterButton(title: title, showID: ref.showID, rules: skipRules)
                            .labelStyle(.iconOnly)
                            .buttonStyle(.borderless)
                            .foregroundStyle(isSkipped ? AnyShapeStyle(.tint) : AnyShapeStyle(.tertiary))
                    }
                }
            }
            if collapses {
                Button(showsAll ? "Show Fewer Chapters" : "Show All \(chapters.count) Chapters") { showsAll.toggle() }
                    .buttonStyle(.themedLink)
                    .padding(.top, 2)
            }
        }
    }
}
