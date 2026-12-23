import Foundation
import SonicModel
import SwiftData

/// What the library is searched for.
public struct LibraryQuery: Sendable, Equatable {
    public let text: String
    /// Narrows the episodes; shows and moments have nothing to filter by.
    public let filter: EpisodeFilter

    public init(text: String, filter: EpisodeFilter = EpisodeFilter()) {
        self.text = text
        self.filter = filter
    }
}

/// Where a transcript has the words that were searched for.
public struct TranscriptMoment: Sendable, Equatable {
    public let ref: EpisodeRef
    /// The first paragraph that has them all, and which one it is.
    public let paragraph: TranscriptParagraph
    public let index: Int
    /// How many paragraphs have them.
    public let count: Int

    public init(ref: EpisodeRef, paragraph: TranscriptParagraph, index: Int, count: Int) {
        self.ref = ref
        self.paragraph = paragraph
        self.index = index
        self.count = count
    }
}

/// What a search finds in the library, by key: the page looks the rows up, so that
/// they change with the library as any other list's do.
public struct LibraryFound: Sendable, Equatable {
    public let query: LibraryQuery
    /// By title.
    public var showIDs: [String] = []
    /// The best match first.
    public var episodes: [EpisodeRef] = []
    public var bookmarkIDs: [String] = []
    public var transcripts: [TranscriptMoment] = []

    public init(query: LibraryQuery) { self.query = query }

    public var isEmpty: Bool {
        showIDs.isEmpty && episodes.isEmpty && bookmarkIDs.isEmpty && transcripts.isEmpty
    }
}

/// Searches everything the library holds: shows, the episodes of all of them, and
/// moments (bookmarks' notes, and the transcripts on this Mac). The rules are
/// SonicModel's; this keeps the text they look at, folded, so that a keystroke
/// reads little from the database. What it keeps is read again after a save that
/// touched it, which the store's bells tell by their counts.
public actor LibrarySearch {
    private let container: ModelContainer
    private let catalogueChanges: ChangeBell
    private let transcriptChanges: ChangeBell

    private struct FoldedShow {
        let id: String
        let text: SearchText
    }

    private struct FoldedTranscript {
        let ref: EpisodeRef
        let paragraphs: [TranscriptParagraph]
        let text: [SearchText]
    }

    private var catalogue: (change: Int, shows: [FoldedShow], episodes: [SearchableEpisode])?
    private var transcripts: (change: Int, rows: [FoldedTranscript])?

    init(container: ModelContainer, catalogue: ChangeBell, transcripts: ChangeBell) {
        self.container = container
        catalogueChanges = catalogue
        transcriptChanges = transcripts
    }

    /// What `query` finds. Nothing typed finds nothing.
    public func find(_ query: LibraryQuery) -> LibraryFound {
        var found = LibraryFound(query: query)
        let terms = SearchTerms(query.text)
        guard !terms.isEmpty, !Task.isCancelled else { return found }
        do {
            // A context of its own each time: a kept one would not see what others saved since.
            let context = ModelContext(container)
            let (shows, episodes) = try readCatalogue(context)
            found.showIDs = shows.filter { terms.matches([$0.text]) }.map(\.id)
            found.episodes = EpisodeSearch.find(
                terms, in: try facts(of: episodes, for: query.filter, context), filter: query.filter
            ).map(\.ref)
            guard MomentSearch.isWorthwhile(terms) else { return found }
            let notes = try context.fetch(FetchDescriptor<Bookmark>()).map {
                MomentSearch.Note(id: $0.bookmarkID, text: $0.note, madeAt: $0.madeAt)
            }
            found.bookmarkIDs = MomentSearch.notes(terms, in: notes).map(\.id)
            found.transcripts = try readTranscripts(context).compactMap { row in
                MomentSearch.transcript(terms, in: row.text).map {
                    TranscriptMoment(
                        ref: row.ref, paragraph: row.paragraphs[$0.paragraph], index: $0.paragraph, count: $0.count)
                }
            }
        } catch {
            SonicLog.db.error("could not search the library: \(String(describing: error), privacy: .public)")
        }
        return found
    }

    private func readCatalogue(_ context: ModelContext) throws -> (shows: [FoldedShow], episodes: [SearchableEpisode]) {
        // Counted before reading: a save meanwhile makes the next search read again.
        let change = catalogueChanges.count
        if let catalogue, catalogue.change == change { return (catalogue.shows, catalogue.episodes) }
        let shows = Show.byTitle(try context.fetch(FetchDescriptor<Show>()))
        let names = Dictionary(shows.map { (ExactString($0.showID), SearchText($0.title)) }) { first, _ in first }
        // Without its notes, which are most of an episode.
        var descriptor = FetchDescriptor<Episode>()
        descriptor.propertiesToFetch = [\.showID, \.guid, \.title, \.listedAt, \.durationSec]
        let episodes = try context.fetch(descriptor).map { episode in
            SearchableEpisode(
                ref: EpisodeRef(showID: episode.showID, guid: episode.guid), title: SearchText(episode.title),
                show: names[ExactString(episode.showID)] ?? SearchText(nil), listedAt: episode.listedAt,
                facts: EpisodeFacts(durationSec: episode.durationSec))
        }
        let folded = shows.map { FoldedShow(id: $0.showID, text: SearchText($0.title ?? $0.feedURL, $0.author)) }
        catalogue = (change, folded, episodes)
        SonicLog.search.debug("search holds \(episodes.count) episodes of \(shows.count) shows")
        return (folded, episodes)
    }

    /// The episodes with what `filter` asks about, read only when it asks.
    private func facts(
        of episodes: [SearchableEpisode], for filter: EpisodeFilter, _ context: ModelContext
    ) throws
        -> [SearchableEpisode]
    {
        guard filter.listened != nil || filter.saved || filter.downloaded else { return episodes }
        var progress: [EpisodeRef: ListeningProgress] = [:]
        if filter.listened != nil {
            for row in try context.fetch(FetchDescriptor<ListeningProgress>()) {
                progress[EpisodeRef(showID: row.showID, guid: row.episodeGuid)] = row
            }
        }
        let saved = filter.saved ? Set(try context.fetch(FetchDescriptor<SavedEpisode>()).map(\.ref)) : []
        let done = DownloadState.done.rawValue
        let downloaded =
            filter.downloaded
            ? Set(try context.fetch(FetchDescriptor<Download>(predicate: #Predicate { $0.state == done })).map(\.ref))
            : []
        return episodes.map { episode in
            var episode = episode
            let listened = progress[episode.ref]
            episode.facts = EpisodeFacts(
                positionSec: listened?.positionSec, durationSec: episode.facts.durationSec, played: listened?.played,
                isDownloaded: downloaded.contains(episode.ref), isSaved: saved.contains(episode.ref))
            return episode
        }
    }

    /// The transcripts on this Mac, the newest episode's first.
    private func readTranscripts(_ context: ModelContext) throws -> [FoldedTranscript] {
        let change = transcriptChanges.count
        if let transcripts, transcripts.change == change { return transcripts.rows }
        let rows = try context.fetch(
            FetchDescriptor<EpisodeTranscript>(predicate: #Predicate { $0.paragraphs != nil }))
        let guids = rows.map(\.episodeGuid)
        var listedAt: [EpisodeRef: Int64] = [:]
        for episode in try context.fetch(Episode.withGuids(guids)) {
            listedAt[EpisodeRef(showID: episode.showID, guid: episode.guid)] = episode.listedAt
        }
        let folded = rows.compactMap { row -> FoldedTranscript? in
            let ref = EpisodeRef(showID: row.showID, guid: row.episodeGuid)
            guard listedAt[ref] != nil, let paragraphs = row.paragraphs.flatMap(TranscriptCodec.decode)
            else { return nil }
            return FoldedTranscript(
                ref: ref, paragraphs: paragraphs, text: paragraphs.map { SearchText($0.text, $0.speaker) })
        }
        .sorted { EpisodeSearch.isBefore((listedAt[$0.ref] ?? 0, $0.ref), (listedAt[$1.ref] ?? 0, $1.ref)) }
        transcripts = (change, folded)
        return folded
    }
}
