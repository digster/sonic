import SonicLibrary
import SonicModel
import SwiftData
import SwiftUI

/// An episode's page: artwork, show, title, date, length and state, its
/// actions (play or resume, Play Next, Play Last, mark played), its chapters,
/// then its show notes with working links and timestamps that play from that
/// moment. Save arrives with sync.
struct EpisodeView: View {
    @Environment(AppModel.self) private var model
    @Query private var matches: [Episode]
    @Query private var chapterSets: [ChapterSet]
    @State private var notes: AttributedString?

    init(showID: String, guid: String) {
        _matches = Query(Episode.withKey(showID: showID, guid: guid))
        _chapterSets = Query(ChapterSet.withKey(showID: showID, guid: guid))
    }

    var body: some View {
        if let episode = matches.first {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    header(episode)
                    actions(episode)
                    if let chapters = chapterSets.first?.chapters, !chapters.isEmpty {
                        ChapterList(ref: episode.ref, chapters: chapters)
                    }
                    Divider()
                    if let notes, !notes.characters.isEmpty {
                        Text(notes)
                            .textSelection(.enabled)
                            .lineSpacing(3)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .environment(
                                \.openURL,
                                OpenURLAction { url in
                                    guard let seconds = ShowNotes.timestampSeconds(url) else { return .systemAction }
                                    model.play(episode.ref, from: Double(seconds))
                                    return .handled
                                })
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
                let limit = episode.progress?.durationSec ?? episode.durationSec ?? .max
                notes = episode.showNotes.map { ShowNotes.attributed($0, timestampsUpTo: limit) }
            }
            .task(id: episode.ref) {
                _ = await model.library.ensureChapters(of: episode.ref, from: episode.chaptersURL)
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

    private func actions(_ episode: Episode) -> some View {
        let ref = episode.ref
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
            .disabled(episode.enclosureURL == nil)
            Button("Play Next") { model.playNext(ref) }
            Button("Play Last") { model.playLast(ref) }
            DownloadButton(ref: ref)
                .disabled(episode.enclosureURL == nil)
            Button(episode.state == .played ? "Mark as Unplayed" : "Mark as Played") {
                model.setPlayed(ref, episode.state != .played)
            }
        }
        .controlSize(.large)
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

/// An episode's chapters: each plays the episode from its start. A long list
/// shows its first `collapsedCount` until asked, so the show notes stay near.
private struct ChapterList: View {
    @Environment(AppModel.self) private var model
    @State private var showsAll = false
    let ref: EpisodeRef
    let chapters: [Chapter]

    private static let collapsedCount = 8

    var body: some View {
        let current = model.player.episode?.ref == ref ? model.player.chapterIndex : nil
        let collapses = chapters.count > Self.collapsedCount + 2
        let shown = collapses && !showsAll ? Array(chapters.prefix(Self.collapsedCount)) : chapters
        VStack(alignment: .leading, spacing: 6) {
            Text("Chapters")
                .font(.headline)
            ForEach(Array(shown.enumerated()), id: \.offset) { index, chapter in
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
            }
            if collapses {
                Button(showsAll ? "Show Fewer Chapters" : "Show All \(chapters.count) Chapters") { showsAll.toggle() }
                    .buttonStyle(.link)
                    .padding(.top, 2)
            }
        }
    }
}
