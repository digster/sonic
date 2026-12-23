import Foundation
import SonicModel
import SwiftData
import Testing

@testable import SonicLibrary

/// What playback keeps in the library: the episode to play, history, Up Next,
/// and the move from a version 1 store to the current schema. The rules are the phone's
/// (`ListeningRepositoryTest`, `QueueRepositoryTest`).
@Suite("Listening")
struct ListeningTests {
    let feedURL = "https://feeds.example.com/copper"
    var showID: String { PodcastID.of(feedURL: feedURL).value }

    private func followed(
        _ items: [Item] = [Item("a"), Item("b", daysAgo: 2), Item("c", daysAgo: 3)]
    ) async throws
        -> Fixture
    {
        let fixture = try Fixture()
        fixture.transport.serve(feedURL, rss(items: items))
        _ = await fixture.library.follow(feedURL)
        return fixture
    }

    private func ref(_ guid: String) -> EpisodeRef { EpisodeRef(showID: showID, guid: guid) }

    // MARK: - The episode to play

    @Test("audio at a plain http address is played and downloaded over https, which is all macOS allows")
    func plainAudio() async throws {
        let fixture = try Fixture()
        fixture.transport.serve("https://a.example.com/feed", rss(items: [Item("old")]))
        guard case .followed(let showID, _) = await fixture.library.follow("https://a.example.com/feed")
        else { throw CancellationError() }
        let context = ModelContext(fixture.container)
        for episode in try context.fetch(FetchDescriptor<Episode>()) {
            episode.enclosureURL = "http://media.example.com/old.mp3"
        }
        try context.save()
        let (ref, secure) = (EpisodeRef(showID: showID, guid: "old"), "https://media.example.com/old.mp3")
        #expect(await fixture.library.playable(ref)?.audioURL.absoluteString == secure)
        #expect(await fixture.library.requestDownload(ref, automatic: false)?.url.absoluteString == secure)
        #expect(await fixture.library.unfinishedDownloads().map(\.url.absoluteString) == [secure])
    }

    @Test("an episode never started plays from the start, with the feed's details")
    func playableFresh() async throws {
        let fixture = try await followed()
        let playable = try #require(await fixture.library.playable(ref("a")))
        #expect(playable.audioURL == URL(string: "https://cdn.example.com/a.mp3"))
        #expect(!playable.isDownloaded)
        #expect(playable.title == "Episode a")
        #expect(playable.showTitle == "Copper Hour")
        #expect(playable.durationSec == 2700)
        #expect(playable.resumeAtSec == 0)
        #expect(playable.playbackSpeed == nil)
    }

    @Test("an episode in progress resumes where it stopped; a played one starts again")
    func playableResume() async throws {
        let fixture = try await followed()
        try await fixture.library.saveProgress(ref("a"), positionSec: 600, durationSec: 2710, played: false)
        try await fixture.library.saveProgress(ref("b"), positionSec: 0, durationSec: 2700, played: true)

        let a = try #require(await fixture.library.playable(ref("a")))
        #expect(a.resumeAtSec == 600)
        #expect(a.durationSec == 2710)
        #expect(try #require(await fixture.library.playable(ref("b"))).resumeAtSec == 0)
    }

    @Test("an unknown episode, or one without audio, cannot play")
    func playableMissing() async throws {
        let fixture = try await followed()
        #expect(await fixture.library.playable(ref("zz")) == nil)
        #expect(await fixture.library.playable(EpisodeRef(showID: "other", guid: "a")) == nil)
    }

    @Test("a finished download plays from its file, and streams once the file is gone")
    func playableDownloaded() async throws {
        let folderURL = FileManager.default.temporaryDirectory.appending(path: "sonic-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folderURL) }
        let folder = DownloadFolder(url: folderURL)
        try folder.create()
        let fixture = try Fixture(downloadFolder: folder)
        fixture.transport.serve(feedURL, rss(items: [Item("a")]))
        _ = await fixture.library.follow(feedURL)
        try fixture.write { context in
            let download = Download(
                showID: showID, episodeGuid: "a", url: "https://cdn.example.com/a.mp3", fileName: "a.mp3",
                state: DownloadState.done.rawValue, requestedAt: 0, automatic: false)
            context.insert(download)
        }
        try Data([1, 2, 3]).write(to: folder.file(named: "a.mp3"))

        let local = try #require(await fixture.library.playable(ref("a")))
        #expect(local.isDownloaded)
        #expect(local.audioURL == folder.file(named: "a.mp3"))

        try FileManager.default.removeItem(at: folder.file(named: "a.mp3"))
        let streamed = try #require(await fixture.library.playable(ref("a")))
        #expect(!streamed.isDownloaded)
        #expect(streamed.audioURL == URL(string: "https://cdn.example.com/a.mp3"))
    }

    // MARK: - History and played state

    @Test("a stretch of listening becomes a history entry from this Mac")
    func history() async throws {
        let fixture = try await followed()
        let started = TestClock.start.adding(milliseconds: -60_000)
        try await fixture.library.recordListening(ref("a"), startedAt: started, listenedSec: 42, completed: true)

        let entries = try fixture.read { try $0.fetch(FetchDescriptor<HistoryEntry>()) }
        #expect(entries.count == 1)
        let entry = try #require(entries.first)
        #expect(entry.showID == showID)
        #expect(entry.episodeGuid == "a")
        #expect(entry.startedAt == started.millisecondsSinceEpoch)
        #expect(entry.listenedSec == 42)
        #expect(entry.completed == true)
        #expect(entry.device == "mac")
        #expect(UUID(uuidString: entry.entryID) != nil)
        #expect(entry.entryID == entry.entryID.lowercased())
    }

    @Test("marking played or unplayed puts the position back to the start")
    func markPlayed() async throws {
        let fixture = try await followed()
        try await fixture.library.saveProgress(ref("a"), positionSec: 600, durationSec: 2700, played: false)
        fixture.clock.advance(minutes: 1)
        try await fixture.library.setPlayed(ref("a"), true)

        var progress = try #require(try fixture.progress().first)
        #expect(progress.played)
        #expect(progress.positionSec == 0)
        #expect(progress.durationSec == 2700)
        #expect(progress.changedAt == TestClock.start.adding(milliseconds: 60_000).millisecondsSinceEpoch)

        try await fixture.library.setPlayed(ref("a"), false)
        progress = try #require(try fixture.progress().first)
        #expect(!progress.played)
        #expect(progress.positionSec == 0)
    }

    // MARK: - Up Next

    @Test("play next and play last move an episode rather than repeat it")
    func queueOrder() async throws {
        let fixture = try await followed()
        let library = fixture.library
        try await library.playLast(ref("a"))
        try await library.playLast(ref("b"))
        try await library.playNext(ref("c"))
        #expect(await library.upNext() == [ref("c"), ref("a"), ref("b")])

        try await library.playLast(ref("c"))
        #expect(await library.upNext() == [ref("a"), ref("b"), ref("c")])
        try await library.playNext(ref("b"))
        #expect(await library.upNext() == [ref("b"), ref("a"), ref("c")])

        let positions = try fixture.read {
            try $0.fetch(FetchDescriptor<QueueEntry>(sortBy: [SortDescriptor(\.position)])).map(\.position)
        }
        #expect(positions == [0, 1, 2])
    }

    @Test("playing a list queues the rest ahead of what was queued")
    func queuePlayNextAll() async throws {
        let fixture = try await followed()
        try await fixture.library.playLast(ref("a"))
        try await fixture.library.playNext([ref("b"), ref("c"), ref("b")])
        #expect(await fixture.library.upNext() == [ref("b"), ref("c"), ref("a")])
    }

    @Test("dragging, removing and clearing keep positions dense")
    func queueEdits() async throws {
        let fixture = try await followed()
        let library = fixture.library
        for guid in ["a", "b", "c"] { try await library.playLast(ref(guid)) }

        try await library.moveInUpNext(fromOffsets: [0], toOffset: 3)
        #expect(await library.upNext() == [ref("b"), ref("c"), ref("a")])
        try await library.removeFromUpNext(ref("c"))
        #expect(await library.upNext() == [ref("b"), ref("a")])
        let positions = try fixture.read {
            try $0.fetch(FetchDescriptor<QueueEntry>(sortBy: [SortDescriptor(\.position)])).map(\.position)
        }
        #expect(positions == [0, 1])
        try await library.clearUpNext()
        #expect(await library.upNext().isEmpty)
    }

    @Test("continuous play takes the first entry that can play and drops the ones that cannot")
    func takeNextPlayable() async throws {
        let fixture = try await followed()
        let library = fixture.library
        try await library.playLast(ref("gone"))
        try await library.playLast(ref("b"))
        try await library.playLast(ref("c"))

        #expect(await library.takeNextPlayable()?.ref == ref("b"))
        #expect(await library.upNext() == [ref("c")])
        #expect(await library.takeNextPlayable()?.ref == ref("c"))
        #expect(await library.takeNextPlayable() == nil)
    }

    @Test(
        "queue moves follow List's onMove",
        arguments: [
            ([0], 3, ["b", "c", "a"]),
            ([2], 0, ["c", "a", "b"]),
            ([1], 1, ["a", "b", "c"]),
            ([1], 2, ["a", "b", "c"]),
            ([0, 2], 2, ["b", "a", "c"]),
            ([0, 1], 3, ["c", "a", "b"]),
        ])
    func queueMove(offsets: [Int], destination: Int, expected: [String]) {
        let queue = ["a", "b", "c"].map(ref)
        #expect(
            QueueOrder.move(queue, fromOffsets: IndexSet(offsets), toOffset: destination) == expected.map(ref))
    }

    @Test("keys are compared exactly: a decomposed é is another episode")
    func exactKeys() {
        let composed = EpisodeRef(showID: "s", guid: "caf\u{E9}")
        let decomposed = EpisodeRef(showID: "s", guid: "cafe\u{301}")
        #expect(composed != decomposed)
        #expect(QueueOrder.distinct([composed, decomposed, composed]) == [composed, decomposed])
    }

    // MARK: - Moving an old store

    @Test("a version 1 store moves to the current version and keeps everything")
    func migration() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "sonic-migration-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = folder.appending(path: "Sonic.store")

        do {
            let v1 = try ModelContainer.library(.file(store), schema: LibrarySchemaV1.self, migrationPlan: nil)
            let context = ModelContext(v1)
            context.insert(Show(showID: "s1", feedURL: "https://example.com/feed", subscribedAt: 1, changedAt: 2))
            context.insert(
                ListeningProgress(showID: "s1", episodeGuid: "e1", positionSec: 300, played: false, changedAt: 3))
            context.insert(Removal(kind: "subscriptions", key1: "s0", removedAt: 4))
            try context.save()
        }

        let current = try ModelContainer.library(.file(store))
        let context = ModelContext(current)
        #expect(try context.fetch(FetchDescriptor<Show>()).map(\.showID) == ["s1"])
        #expect(try context.fetch(FetchDescriptor<ListeningProgress>()).map(\.positionSec) == [300])
        #expect(try context.fetch(FetchDescriptor<Removal>()).map(\.key1) == ["s0"])
        context.insert(QueueEntry(showID: "s1", episodeGuid: "e1", position: 0))
        try context.save()
        #expect(try context.fetchCount(FetchDescriptor<QueueEntry>()) == 1)
    }
}
