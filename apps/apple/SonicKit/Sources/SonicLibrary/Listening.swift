import Foundation
import SonicModel
import SwiftData

// What playback asks of the library: an episode ready to play, its progress,
// its listening history, and Up Next. The rules are the phone's
// (`ListeningRepository` and `QueueRepository` in :core:data).

/// An episode as the player needs it: where its audio is, what to show while
/// it plays, and where to start.
public struct PlayableEpisode: Sendable, Equatable {
    public let ref: EpisodeRef
    public let title: String?
    public let showTitle: String?
    /// The downloaded file when there is one, else the feed's enclosure.
    public let audioURL: URL
    public let isDownloaded: Bool
    /// The kind of audio, as the feed has it.
    public let audioType: String?
    public let artworkURL: String?
    /// The length the feed or an earlier play gave; the player learns the real one.
    public let durationSec: Int64?
    /// Where it was left: the saved position, or 0 when the episode was played or never started.
    public let resumeAtSec: Int64
    /// The show's own speed, when it has one (a synced choice).
    public var playbackSpeed: Double?
    /// The show's skips at both ends.
    public var trim: EpisodeTrim
    /// The words by which the show skips chapters.
    public var skipChapters: [String]
    /// The podcast:chapters file the feed names.
    public let chaptersURL: String?

    public init(
        ref: EpisodeRef, title: String?, showTitle: String?, audioURL: URL, isDownloaded: Bool,
        audioType: String? = nil,
        artworkURL: String?, durationSec: Int64?, resumeAtSec: Int64, playbackSpeed: Double?,
        trim: EpisodeTrim = EpisodeTrim(),
        skipChapters: [String] = [], chaptersURL: String?
    ) {
        self.ref = ref
        self.title = title
        self.showTitle = showTitle
        self.audioURL = audioURL
        self.isDownloaded = isDownloaded
        self.audioType = audioType
        self.artworkURL = artworkURL
        self.durationSec = durationSec
        self.resumeAtSec = resumeAtSec
        self.playbackSpeed = playbackSpeed
        self.trim = trim
        self.skipChapters = skipChapters
        self.chaptersURL = chaptersURL
    }

    /// Where it goes on by itself: where it was left, or the intro's end.
    public var startAtSec: Int64 { trim.start(leftAtSec: resumeAtSec, durationSec: durationSec) }
}

/// What the store knows about an episode to play, before the download folder is checked.
struct PlayableRecord: Sendable {
    let title: String?
    let showTitle: String?
    let enclosureURL: String?
    let enclosureType: String?
    let artworkURL: String?
    let durationSec: Int64?
    let resumeAtSec: Int64
    let playbackSpeed: Double?
    let trim: EpisodeTrim
    let skipChapters: [String]
    let chaptersURL: String?
    /// The finished download's file name, if any.
    let downloadedFile: String?
}

/// Up Next's order changes, as pure functions of the list, so the rules are
/// tested apart from the database. Every result holds an episode at most once.
public enum QueueOrder {
    /// `ref` first, taken from wherever it was.
    public static func playNext(_ ref: EpisodeRef, in queue: [EpisodeRef]) -> [EpisodeRef] {
        [ref] + queue.filter { $0 != ref }
    }

    /// `refs` first, in their order, ahead of the rest (playing a list's first
    /// episode queues the others this way).
    public static func playNext(_ refs: [EpisodeRef], in queue: [EpisodeRef]) -> [EpisodeRef] {
        let front = distinct(refs)
        let taken = Set(front)
        return front + queue.filter { !taken.contains($0) }
    }

    /// `ref` last, taken from wherever it was.
    public static func playLast(_ ref: EpisodeRef, in queue: [EpisodeRef]) -> [EpisodeRef] {
        queue.filter { $0 != ref } + [ref]
    }

    /// Moves the entries at `offsets` to before `destination`, as `List`'s
    /// `onMove` reports a drag.
    public static func move(
        _ queue: [EpisodeRef], fromOffsets offsets: IndexSet, toOffset destination: Int
    )
        -> [EpisodeRef]
    {
        // SwiftUI's `move(fromOffsets:toOffset:)`, without SwiftUI: the moved
        // entries keep their order and land where the drag dropped them.
        let destination = min(max(0, destination), queue.count)
        let moving = offsets.filter { $0 < queue.count }.map { queue[$0] }
        var rest = queue.enumerated().filter { !offsets.contains($0.offset) }.map(\.element)
        rest.insert(contentsOf: moving, at: destination - offsets.count(in: 0..<destination))
        return rest
    }

    /// The list without repeats, first occurrence kept.
    public static func distinct(_ refs: [EpisodeRef]) -> [EpisodeRef] {
        var seen = Set<EpisodeRef>()
        return refs.filter { seen.insert($0).inserted }
    }
}

// MARK: - The store's side

extension LibraryStore {
    /// The device name history entries carry (the contract's `device` enum).
    static let device = "mac"

    /// What the player needs to know about an episode, or nil when there is no
    /// audio for it. The library's own copy comes first; an episode of a show
    /// that is not followed (in an imported playlist, say) plays from the
    /// details a playlist or saved entry keeps of it.
    func playableRecord(showID: String, guid: String) throws -> PlayableRecord? {
        let episode = try episode(showID, guid)
        let cached =
            episode?.enclosureURL == nil ? try cachedDetails(of: EpisodeRef(showID: showID, guid: guid)) : nil
        let show = try show(showID)
        let progress = try progress(showID, guid)
        let download = try download(showID, guid)
        let downloadedFile = download?.state == DownloadState.done.rawValue ? download?.fileName : nil
        let enclosureURL = episode?.enclosureURL ?? cached?.enclosureURL
        guard enclosureURL != nil || downloadedFile != nil else { return nil }
        return PlayableRecord(
            title: episode?.title ?? cached?.title,
            showTitle: show?.title ?? cached?.showTitle,
            enclosureURL: enclosureURL,
            enclosureType: episode?.enclosureType,
            artworkURL: episode?.imageURL ?? show?.imageURL,
            durationSec: progress?.durationSec ?? episode?.durationSec ?? cached?.durationSec,
            resumeAtSec: progress.map { $0.played ? 0 : max(0, $0.positionSec) } ?? 0,
            playbackSpeed: show?.playbackSpeed,
            trim: EpisodeTrim(introSec: show?.skipIntroSec, outroSec: show?.skipOutroSec),
            skipChapters: SyncRecords.skipChapters(in: show?.extrasJSON),
            chaptersURL: episode?.chaptersURL,
            downloadedFile: downloadedFile)
    }

    /// Adds one stretch of listening to the history.
    func recordListening(
        entryID: String, showID: String, guid: String, startedAt: Int64, listenedSec: Int64, completed: Bool
    ) throws {
        try saving {
            modelContext.insert(
                HistoryEntry(
                    entryID: entryID, showID: showID, episodeGuid: guid, startedAt: startedAt,
                    listenedSec: listenedSec, completed: completed, device: Self.device))
        }
    }

    /// Marks an episode played (position back to 0) or unplayed (from the start).
    func setPlayed(showID: String, guid: String, played: Bool, now: Int64) throws {
        let duration =
            try progress(showID, guid)?.durationSec ?? episode(showID, guid)?.durationSec
            ?? cachedDetails(of: EpisodeRef(showID: showID, guid: guid))?.durationSec
        try setProgress(
            showID: showID, episodeGuid: guid, positionSec: 0, durationSec: duration, played: played, now: now)
    }

    // MARK: Up Next

    /// Up Next, in order.
    func queue() throws -> [EpisodeRef] {
        try queueEntries().map { EpisodeRef(showID: $0.showID, guid: $0.episodeGuid) }
    }

    /// Changes Up Next in one save: `change` gets the queue and returns the new one.
    /// Returns the new queue.
    @discardableResult
    func editQueue(_ change: @Sendable ([EpisodeRef]) -> [EpisodeRef]) throws -> [EpisodeRef] {
        let entries = try queueEntries()
        let wanted = QueueOrder.distinct(change(entries.map(\.ref)))
        try writeQueue(wanted, over: entries)
        return wanted
    }

    /// Takes the first entry off Up Next, if any.
    func popNext() throws -> EpisodeRef? {
        let entries = try queueEntries()
        guard let first = entries.first else { return nil }
        try writeQueue(entries.dropFirst().map(\.ref), over: entries)
        return first.ref
    }

    /// Makes the queue `wanted`: positions are rewritten densely from 0, new
    /// entries inserted and dropped ones deleted, in one save.
    private func writeQueue(_ wanted: [EpisodeRef], over entries: [QueueEntry]) throws {
        try saving {
            var existing: [EpisodeRef: QueueEntry] = [:]
            for entry in entries { existing[entry.ref] = entry }
            for (position, ref) in wanted.enumerated() {
                if let entry = existing.removeValue(forKey: ref) {
                    if entry.position != position { entry.position = position }
                } else {
                    modelContext.insert(QueueEntry(showID: ref.showID, episodeGuid: ref.guid, position: position))
                }
            }
            for entry in existing.values { modelContext.delete(entry) }
        }
    }

    private func queueEntries() throws -> [QueueEntry] {
        try modelContext.fetch(FetchDescriptor<QueueEntry>(sortBy: [SortDescriptor(\.position)]))
    }

    // MARK: Lookups

    func download(_ showID: String, _ guid: String) throws -> Download? {
        var descriptor = FetchDescriptor<Download>(
            predicate: #Predicate { $0.showID == showID && $0.episodeGuid == guid })
        descriptor.fetchLimit = 1
        return try modelContext.fetch(descriptor).first
    }
}

extension QueueEntry {
    /// The queued episode's key.
    public var ref: EpisodeRef { EpisodeRef(showID: showID, guid: episodeGuid) }
}

// MARK: - The library's side

extension Library {
    /// An episode ready to play, or nil when there is no audio for it (nothing
    /// knows the episode, or its feed item has no enclosure).
    ///
    /// A finished download plays from its file, if the file is still there;
    /// otherwise the episode streams. `forSpeaker`: always its stream, as a speaker
    /// fetches the audio itself and cannot read a file on this Mac.
    public func playable(_ ref: EpisodeRef, forSpeaker: Bool = false) async -> PlayableEpisode? {
        let record: PlayableRecord
        do {
            guard let found = try await store.playableRecord(showID: ref.showID, guid: ref.guid) else { return nil }
            record = found
        } catch {
            SonicLog.db.error("could not read \(ref.description, privacy: .public): \(String(describing: error))")
            return nil
        }
        let local = forSpeaker ? nil : record.downloadedFile.flatMap { downloadFolder?.existingFile(named: $0) }
        guard var audio = local ?? record.enclosureURL.flatMap(URL.init(string:)) else { return nil }
        if local == nil { audio = await audioRoute.best(for: audio) }
        return PlayableEpisode(
            ref: ref, title: record.title, showTitle: record.showTitle, audioURL: audio, isDownloaded: local != nil,
            audioType: record.enclosureType, artworkURL: record.artworkURL, durationSec: record.durationSec,
            resumeAtSec: record.resumeAtSec,
            playbackSpeed: record.playbackSpeed, trim: record.trim, skipChapters: record.skipChapters,
            chaptersURL: record.chaptersURL)
    }

    /// Records one stretch of listening (decision D8: history syncs).
    public func recordListening(
        _ ref: EpisodeRef, startedAt: Instant, listenedSec: Int64, completed: Bool
    )
        async throws
    {
        try await store.recordListening(
            entryID: UUID().uuidString.lowercased(), showID: ref.showID, guid: ref.guid,
            startedAt: startedAt.millisecondsSinceEpoch, listenedSec: listenedSec, completed: completed)
    }

    /// Saves where an episode is: the player calls this as it plays.
    public func saveProgress(_ ref: EpisodeRef, positionSec: Int64, durationSec: Int64?, played: Bool) async throws {
        try await setProgress(
            showID: ref.showID, episodeGuid: ref.guid, positionSec: positionSec, durationSec: durationSec,
            played: played)
    }

    /// Marks an episode played or unplayed, from a list's menu.
    public func setPlayed(_ ref: EpisodeRef, _ played: Bool) async throws {
        try await store.setPlayed(
            showID: ref.showID, guid: ref.guid, played: played, now: clock.now().millisecondsSinceEpoch)
    }

    // MARK: Up Next

    /// Up Next, in order.
    public func upNext() async -> [EpisodeRef] {
        (try? await store.queue()) ?? []
    }

    /// Puts `ref` at the front of Up Next.
    public func playNext(_ ref: EpisodeRef) async throws {
        try await store.editQueue { QueueOrder.playNext(ref, in: $0) }
    }

    /// Puts `refs` at the front of Up Next, in their order.
    public func playNext(_ refs: [EpisodeRef]) async throws {
        try await store.editQueue { QueueOrder.playNext(refs, in: $0) }
    }

    /// Puts `ref` at the end of Up Next.
    public func playLast(_ ref: EpisodeRef) async throws {
        try await store.editQueue { QueueOrder.playLast(ref, in: $0) }
    }

    /// Takes `ref` out of Up Next (starting an episode does this too).
    public func removeFromUpNext(_ ref: EpisodeRef) async throws {
        try await store.editQueue { $0.filter { $0 != ref } }
    }

    /// Reorders Up Next as a drag in its list did.
    public func moveInUpNext(fromOffsets offsets: IndexSet, toOffset destination: Int) async throws {
        try await store.editQueue { QueueOrder.move($0, fromOffsets: offsets, toOffset: destination) }
    }

    /// Empties Up Next.
    public func clearUpNext() async throws {
        try await store.editQueue { _ in [] }
    }

    /// Continuous play's choice of what comes next: entries come off the front
    /// of Up Next until one can play. One that cannot (gone from the library,
    /// or without audio) is dropped rather than left to block the queue.
    public func takeNextPlayable(forSpeaker: Bool = false) async -> PlayableEpisode? {
        while let next = try? await store.popNext() {
            if let playable = await playable(next, forSpeaker: forSpeaker) { return playable }
            SonicLog.player.info("dropped \(next.description, privacy: .public) from Up Next: nothing to play")
        }
        return nil
    }
}
