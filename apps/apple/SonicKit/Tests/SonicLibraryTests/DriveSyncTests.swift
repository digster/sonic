import Foundation
import SonicDrive
import SonicDriveTestSupport
import SonicModel
import SonicSync
import SwiftData
import Testing

@testable import SonicLibrary

/// One Mac with its own library, sync cache and clock.
struct Device {
    let fixture: Fixture
    let cache: SyncCache
    let sync: DriveSync

    var library: Library { fixture.library }
    var store: LibraryStore { fixture.library.store }
    var clock: TestClock { fixture.clock }

    init(_ drive: InMemoryDrive) throws {
        fixture = try Fixture()
        cache = SyncCache(
            directory: FileManager.default.temporaryDirectory.appending(path: "sonic-sync-\(UUID().uuidString)"))
        sync = DriveSync(
            library: fixture.library, drive: drive, cache: cache, clock: fixture.clock,
            generatedBy: "sonic-mac/0.1.0")
    }

    /// Follows a show without a feed, as of now.
    func follow(_ id: String, title: String? = "Copper Hour", change: (Show) -> Void = { _ in }) throws {
        let now = clock.now().millisecondsSinceEpoch
        try fixture.write { context in
            let show = Show(
                showID: id, feedURL: "https://feeds.example.com/\(id).xml", subscribedAt: now, changedAt: now)
            show.title = title
            change(show)
            context.insert(show)
        }
    }

    func changeShow(_ id: String, _ change: (Show) -> Void) throws {
        try fixture.write { context in
            change(try #require(try context.fetch(Show.withID(id)).first))
        }
    }

    func saveProgress(_ ref: EpisodeRef, _ position: Int64, played: Bool = false) async throws {
        try await library.saveProgress(ref, positionSec: position, durationSec: 3600, played: played)
    }

    func progress(_ ref: EpisodeRef) throws -> ListeningProgress? {
        try fixture.progress().first { $0.showID == ref.showID && $0.episodeGuid == ref.guid }
    }

    func savedGuids() throws -> [String] {
        try fixture.read { try $0.fetch(SavedEpisode.all()).map(\.episodeGuid).sorted() }
    }

    func history() throws -> [HistoryEntry] {
        try fixture.read { try $0.fetch(FetchDescriptor<HistoryEntry>()) }
    }

    func playlist(_ id: String) throws -> (name: String, guids: [String])? {
        try fixture.read { context in
            guard let playlist = try context.fetch(Playlist.withID(id)).first else { return nil }
            return (playlist.name, try context.fetch(PlaylistItem.ofPlaylist(id)).map(\.episodeGuid))
        }
    }
}

/// Two devices and one Drive, as the phone and the Mac are: the phone's
/// `DriveSyncTest`, and what is the Mac's own.
@Suite("Drive sync")
struct DriveSyncTests {
    static let show = "917393e3-1b1e-5cef-ace4-edaa54e1f810"
    static let other = "0f6e1c9a-52c4-5d0b-9d4e-3a1b7c2e8f10"
    static let episode = EpisodeRef(showID: show, guid: "ep-1")

    let drive = InMemoryDrive()
    let folder: String
    let a: Device
    let b: Device

    init() throws {
        folder = drive.makeFolder()
        a = try Device(drive)
        b = try Device(drive)
    }

    @discardableResult
    private func run(
        _ device: Device, _ mode: MergeMode = .sync, _ approvals: Set<SyncApproval> = []
    ) async throws -> SyncReport {
        try await device.sync.sync(folderID: folder, mode: mode, approvals: approvals)
    }

    private func file(_ name: String) throws -> JSONObject? {
        try drive.read(folder, name).flatMap { try StrictJSONParser.parse($0).objectValue }
    }

    private func records(_ name: String, _ array: String) throws -> [JSONObject] {
        try #require(try file(name)?.array(array)).compactMap(\.objectValue)
    }

    @Test("the chapters a show skips reach the other device, and going from one they go from both")
    func skipChapters() async throws {
        try a.follow(Self.show)
        try await a.library.setSkipChapters(of: Self.show, ["Sponsors", "Ads"])
        try await run(a)
        try await run(b)
        func rules(_ device: Device) throws -> [String] {
            try device.fixture.read {
                ShowSettings(try #require(try $0.fetch(Show.withID(Self.show)).first)).skipChapters
            }
        }
        #expect(try rules(b) == ["Sponsors", "Ads"])
        b.clock.advance(minutes: 1)
        try await b.library.setSkipChapters(of: Self.show, [])
        try await run(b)
        #expect(try records("subscriptions.json", "podcasts").first?["settings"] == nil)
        try await run(a)
        #expect(try rules(a).isEmpty)
    }

    @Test("the first device to connect uploads everything it has, as valid canonical files")
    func firstUpload() async throws {
        try a.follow(Self.show)
        try await a.library.setSaved(Self.episode, true)
        try await a.saveProgress(Self.episode, 120)
        try await a.library.recordListening(
            Self.episode, startedAt: a.clock.now(), listenedSec: 120, completed: false)
        try await a.library.createPlaylist(named: "Road trip", adding: [Self.episode])

        let report = try await run(a, .firstConnect)

        #expect(
            Set(report.uploaded) == [
                "subscriptions.json", "saved.json", "progress.json", "playlists.json", "bookmarks.json",
                "digests.json", "history-2026.json",
            ])
        #expect(report.deviceHadData)
        #expect(!report.driveHadData)
        #expect(report.addedToDrive.total == 5)
        for name in report.uploaded {
            let kind = try #require(Kind.of(fileName: name))
            let checked = Validator.validate(
                kind, bytes: try #require(drive.read(folder, name)), fileYear: kind == .history ? 2026 : nil,
                checkCanonical: true)
            #expect(checked.outcome == .valid, "\(name): \(checked.errors)")
            #expect(checked.canonical == true, "\(name)")
            #expect(checked.document?.string("generatedBy") == "sonic-mac/0.1.0")
        }
        #expect(try records("subscriptions.json", "podcasts").map { $0.string("id") } == [Self.show])
        #expect(try records("history-2026.json", "entries").first?.string("device") == "mac")
    }

    @Test("a second device with nothing takes Drive's library, and the new shows are to be read")
    func secondDevice() async throws {
        try a.follow(Self.show, title: "Harbour Lights")
        try await a.library.setSaved(Self.episode, true)
        try await a.saveProgress(Self.episode, 120)
        try await a.library.recordListening(Self.episode, startedAt: a.clock.now(), listenedSec: 120, completed: true)
        let list = try await a.library.createPlaylist(
            named: "Road trip", adding: [EpisodeRef(showID: Self.other, guid: "z"), Self.episode])
        try await run(a, .firstConnect)

        let preview = try await b.sync.preview(folderID: folder)
        #expect(!preview.deviceHadData)
        #expect(preview.driveHadData)
        #expect(
            preview.addedHere == SyncCounts(shows: 1, savedEpisodes: 1, playlists: 1, progress: 1, historyEntries: 1))
        #expect(try b.fixture.shows().isEmpty)  // a preview changes nothing

        let report = try await run(b, .firstConnect)

        #expect(report.toRefresh == [Self.show])
        #expect(try b.fixture.show(Self.show)?.title == "Harbour Lights")
        #expect(try b.savedGuids() == ["ep-1"])
        #expect(try b.progress(Self.episode)?.positionSec == 120)
        #expect(try b.history().map(\.listenedSec) == [120])
        let copied = try #require(try b.playlist(list))
        #expect(copied.name == "Road trip")
        #expect(copied.guids == ["z", "ep-1"])  // play order, not key order
        #expect(report.uploaded.isEmpty)  // Drive already had all of it
        #expect(try await a.store.syncFingerprint() == b.store.syncFingerprint())
    }

    @Test("files nobody changed are neither downloaded nor uploaded again")
    func quiet() async throws {
        try a.follow(Self.show)
        try await run(a, .firstConnect)
        try await run(b, .firstConnect)
        drive.clearCalls()
        try await run(b)
        #expect(drive.calls == ["file", "list"])
    }

    @Test("changes on both devices meet, and a removal reaches the other device")
    func changesMeet() async throws {
        try a.follow(Self.show)
        try a.follow(Self.other)
        let list = try await a.library.createPlaylist(named: "Road trip", adding: [Self.episode])
        try await run(a, .firstConnect)
        try await run(b, .firstConnect)
        try await b.saveProgress(Self.episode, 300)

        a.clock.advance(minutes: 1)
        try await a.library.unfollow(Self.show)
        try await a.library.deletePlaylist(list)
        b.clock.advance(minutes: 2)
        try await b.library.setSaved(EpisodeRef(showID: Self.other, guid: "ep-9"), true)
        for device in [a, b, a] { try await run(device) }

        for device in [a, b] {
            #expect(try device.fixture.shows().map(\.showID) == [Self.other])
            #expect(try device.savedGuids() == ["ep-9"])
            #expect(try device.playlist(list) == nil)
            #expect(Set(try device.fixture.removals().map(\.kind)) == ["subscriptions", "playlists"])
        }
        #expect(try b.fixture.read { try $0.fetch(FetchDescriptor<PlaylistItem>()) }.isEmpty)
        // Unfollowing keeps what was listened to.
        #expect(try b.progress(Self.episode)?.positionSec == 300)
        #expect(try await a.store.syncFingerprint() == b.store.syncFingerprint())
    }

    @Test("fields this version does not know survive a round trip, at every level")
    func unknownFields() async throws {
        let stamp = TestClock.start.canonical
        drive.write(
            folder, "subscriptions.json",
            """
            {"schemaVersion": 1, "updatedAt": "\(stamp)", "generatedBy": "sonic-android/2.0", "futureTop": [3, 1],
             "podcasts": [{"id": "\(Self.show)", "feedUrl": "https://feeds.example.com/s.xml", "changedAt": "\(stamp)",
               "subscribedAt": "\(stamp)", "futureRecord": {"x": 1},
               "settings": {"playbackSpeed": 1.5, "futureSetting": true}, "ids": {"futureId": "z"}}],
             "removed": []}
            """)
        drive.write(
            folder, "playlists.json",
            """
            {"schemaVersion": 1, "updatedAt": "\(stamp)", "generatedBy": "sonic-android/2.0", "removed": [],
             "playlists": [{"id": "\(Self.other)", "name": "Mix", "changedAt": "\(stamp)", "futureList": 7,
               "items": [{"podcastId": "\(Self.show)", "episodeGuid": "a", "futureItem": "y"}]}]}
            """)
        try await run(b)
        #expect(try b.fixture.show(Self.show)?.playbackSpeed == 1.5)

        b.clock.advance(minutes: 1)
        try b.changeShow(Self.show) { show in
            show.autoDownload = "all"
            show.changedAt = b.clock.now().millisecondsSinceEpoch
        }
        try await b.library.renamePlaylist(Self.other, to: "Mixed")
        try await run(b)

        let record = try #require(try records("subscriptions.json", "podcasts").first)
        let settings = record["settings"]?.objectValue
        #expect(settings?.string("autoDownload") == "all")
        #expect(settings?["playbackSpeed"] == .number(.of(1.5)))
        #expect(settings?["futureSetting"] == .bool(true))
        #expect(record["futureRecord"] == .object(JSONObject([("x", .number(.of(1)))])))
        #expect(record["ids"]?.objectValue?.string("futureId") == "z")
        #expect(try file("subscriptions.json")?["futureTop"] == .array([.number(.of(3)), .number(.of(1))]))
        let list = try #require(try records("playlists.json", "playlists").first)
        #expect(list.string("name") == "Mixed")
        #expect(list["futureList"] == .number(.of(7)))
        #expect(list.array("items")?.first?.objectValue?.string("futureItem") == "y")
    }

    @Test("a file from a newer Sonic is neither applied nor overwritten, and the rest still syncs")
    func newerFile() async throws {
        try a.follow(Self.show)
        try await a.library.setSaved(Self.episode, true)
        let newer = #"{"schemaVersion": 2, "podcasts": "a new shape"}"#
        drive.write(folder, "subscriptions.json", newer)

        let report = try await run(a)

        #expect(report.issues == [.newer(file: "subscriptions.json")])
        #expect(drive.read(folder, "subscriptions.json") == Array(newer.utf8))
        #expect(try file("saved.json") != nil)
    }

    @Test("an unreadable file waits for the owner, then is replaced in place")
    func unreadableFile() async throws {
        try await a.library.setSaved(Self.episode, true)
        let broken = #"{"schemaVersion": 1, "#
        drive.write(folder, "saved.json", broken)

        let report = try await run(a)
        guard case .unreadable(file: "saved.json", _) = report.issues.first else {
            Issue.record("got \(report.issues)")
            return
        }
        #expect(drive.read(folder, "saved.json") == Array(broken.utf8))

        try await run(a, .sync, [.replaceUnreadable(file: "saved.json")])

        #expect(drive.names(in: folder).filter { $0 == "saved.json" }.count == 1)
        #expect(try records("saved.json", "episodes").map { $0.string("episodeGuid") } == ["ep-1"])
    }

    @Test("a list that would unfollow everything waits for the owner")
    func emptyLibrary() async throws {
        try a.follow(Self.show)
        try a.follow(Self.other)
        try await run(a, .firstConnect)
        try await run(b, .firstConnect)
        b.clock.advance(minutes: 1)
        try await b.library.unfollow(Self.show)
        try await b.library.unfollow(Self.other)
        try await run(b)

        a.clock.advance(minutes: 2)
        #expect(try await run(a).issues == [.emptyLibrary(showsHere: 2)])
        #expect(try a.fixture.shows().count == 2)

        try await run(a, .sync, [.emptyLibrary])
        #expect(try a.fixture.shows().isEmpty)
    }

    @Test("the first connect removes nothing, and restamps what it keeps")
    func firstConnectKeeps() async throws {
        try a.follow(Self.show)
        try await run(a, .firstConnect)
        a.clock.advance(minutes: 10)
        try await a.library.unfollow(Self.show)
        try await run(a)
        try b.follow(Self.show)  // followed before the removal
        b.clock.advance(minutes: 20)

        try await run(b, .firstConnect)

        #expect(try b.fixture.show(Self.show)?.changedAt == b.clock.now().millisecondsSinceEpoch)
        #expect(try records("subscriptions.json", "podcasts").map { $0.string("id") } == [Self.show])
    }

    @Test("copies two devices created at once are merged and the extra one put in the bin")
    func duplicates() async throws {
        let stamp = TestClock.start.canonical
        func saved(_ guid: String) -> String {
            """
            {"schemaVersion": 1, "updatedAt": "\(stamp)", "generatedBy": "sonic-android/1.0",
             "episodes": [{"podcastId": "\(Self.show)", "episodeGuid": "\(guid)", "changedAt": "\(stamp)"}],
             "removed": []}
            """
        }
        drive.write(folder, "saved.json", saved("one"))
        drive.addDuplicate(folder, "saved.json", saved("two"))

        try await run(a)

        #expect(try a.savedGuids() == ["one", "two"])
        #expect(drive.calls.contains("trash:saved.json"))
        #expect(try records("saved.json", "episodes").map { $0.string("episodeGuid") } == ["one", "two"])
    }

    @Test("a show moved on another device takes its new address and is read again; its feed details stay")
    func movedShow() async throws {
        try a.follow(Self.show)
        try await run(a, .firstConnect)
        try await run(b, .firstConnect)
        try b.changeShow(Self.show) { show in
            show.etag = "\"v1\""
            show.title = "Local title"
        }

        a.clock.advance(minutes: 1)
        try a.changeShow(Self.show) { show in
            show.feedURL = "https://new.example.com/feed"
            show.changedAt = a.clock.now().millisecondsSinceEpoch
            show.title = "Theirs"
        }
        try await run(a)
        let report = try await run(b)

        let moved = try #require(try b.fixture.show(Self.show))
        #expect(moved.feedURL == "https://new.example.com/feed")
        #expect(moved.etag == nil)
        #expect(moved.title == "Local title")
        #expect(report.toRefresh == [Self.show])
    }

    @Test("history files are per year and merge as a union")
    func history() async throws {
        let lastYear = try #require(Instant(year: 2025, month: 6, day: 1))
        let now = a.clock.now()
        try await a.library.recordListening(
            EpisodeRef(showID: Self.show, guid: "old"), startedAt: lastYear, listenedSec: 60, completed: true)
        try await a.library.recordListening(Self.episode, startedAt: now, listenedSec: 60, completed: false)
        try await b.library.recordListening(Self.episode, startedAt: now, listenedSec: 30, completed: false)

        for device in [a, b, a] { try await run(device) }

        #expect(try records("history-2025.json", "entries").count == 1)
        #expect(try records("history-2026.json", "entries").count == 2)
        #expect(try a.history().count == 3)
        #expect(try b.history().count == 3)
    }

    @Test("a record this Mac could not write validly is reported, not uploaded")
    func cannotWrite() async throws {
        try a.follow(Self.show) { $0.folder = "" }
        let report = try await run(a)
        guard case .cannotWrite(file: "subscriptions.json", _) = report.issues.first else {
            Issue.record("got \(report.issues)")
            return
        }
        #expect(drive.read(folder, "subscriptions.json") == nil)
    }

    @Test("a folder deleted or put in the bin stops sync")
    func folderGone() async throws {
        await #expect(throws: SyncFolderGone.self) {
            try await a.sync.sync(folderID: "never-was", mode: .sync)
        }
        drive.bin(folder)
        await #expect(throws: SyncFolderGone.self) { try await run(a) }
    }

    @Test("a change made here while syncing is kept, and goes with the next sync")
    func changedMeanwhile() async throws {
        try await a.saveProgress(Self.episode, 100)
        try await run(a, .firstConnect)
        try await run(b, .firstConnect)
        b.clock.advance(minutes: 5)
        try await b.saveProgress(Self.episode, 500)
        try await run(b)

        // The snapshot is taken, then the player moves on before the merge is written.
        a.clock.advance(minutes: 6)
        let snapshot = try await a.store.syncSnapshot(.progress)
        try await a.saveProgress(Self.episode, 160)
        let merged = try #require(try file("progress.json"))
        let applied = try await a.store.applySync(merged, over: snapshot)

        #expect(applied.skipped == 1)
        #expect(try a.progress(Self.episode)?.positionSec == 160)

        try await run(a)  // here is newer than there
        try await run(b)
        #expect(try b.progress(Self.episode)?.positionSec == 160)
    }

    @Test("the fingerprint moves with synced data, not with a feed's bookkeeping")
    func fingerprint() async throws {
        try a.follow(Self.show)
        let before = try await a.store.syncFingerprint()
        try a.changeShow(Self.show) { show in
            show.etag = "\"v2\""
            show.lastRefreshAt = 5
        }
        #expect(try await a.store.syncFingerprint() == before)
        try await a.library.setSaved(Self.episode, true)
        #expect(try await a.store.syncFingerprint() != before)
    }

    // MARK: The Mac's own

    @Test("progress from Drive shows on an episode already here, and waits for one that is not")
    func progressLinks() async throws {
        let feedURL = "https://feeds.example.com/copper"
        b.fixture.transport.serve(feedURL, rss(items: [Item("a"), Item("b")]))
        guard case .followed(let showID, _) = await b.library.follow(feedURL) else {
            Issue.record("not followed")
            return
        }
        for guid in ["a", "not-yet"] { try await a.saveProgress(EpisodeRef(showID: showID, guid: guid), 90) }
        try await run(a, .firstConnect)
        try await run(b, .firstConnect)

        let linked = try b.fixture.episodes(showID).first { $0.guid == "a" }?.progress?.positionSec
        #expect(linked == 90)
        #expect(try b.progress(EpisodeRef(showID: showID, guid: "not-yet"))?.episode == nil)

        b.fixture.transport.serve(feedURL, rss(items: [Item("a"), Item("b"), Item("not-yet")]))
        _ = await b.library.refresh(showID)
        let later = try b.fixture.episodes(showID).first { $0.guid == "not-yet" }?.progress?.positionSec
        #expect(later == 90)
    }

    @Test("a playlist edited elsewhere is replaced whole: order, new and dropped episodes")
    func playlistEdits() async throws {
        let refs = ["a", "b", "c"].map { EpisodeRef(showID: Self.show, guid: $0) }
        let list = try await a.library.createPlaylist(named: "Mix", adding: refs)
        try await run(a, .firstConnect)
        try await run(b, .firstConnect)

        a.clock.advance(minutes: 1)
        try await a.library.removeFromPlaylist(list, [refs[1]])
        try await a.library.addToPlaylist(list, [EpisodeRef(showID: Self.show, guid: "d")])
        try await a.library.reorderPlaylist(list, as: [refs[2], refs[0]])
        try await run(a)
        try await run(b)

        #expect(try b.playlist(list)?.guids == ["c", "a", "d"])
        #expect(try await a.store.syncFingerprint() == b.store.syncFingerprint())
    }

    @Test("text that only looks the same is still a difference, and settles in one sync")
    func exactText() async throws {
        try await a.library.createPlaylist(named: "Caf\u{E9}")
        try await run(a, .firstConnect)
        try await run(b, .firstConnect)
        let list = try #require(try records("playlists.json", "playlists").first?.string("id"))

        b.clock.advance(minutes: 1)
        try await b.library.renamePlaylist(list, to: "Cafe\u{301}")
        try await run(b)
        try await run(a)

        #expect(try a.playlist(list)?.name.unicodeScalars.count == 5)
        #expect(try await a.store.syncFingerprint() == b.store.syncFingerprint())
    }

    @Test("rows with keys the contract refuses stay here and do not spoil the file")
    func refusedKeys() async throws {
        try await a.saveProgress(EpisodeRef(showID: "not-a-uuid", guid: "x"), 5)
        try await a.saveProgress(EpisodeRef(showID: Self.show, guid: ""), 5)
        try await a.saveProgress(Self.episode, 5)
        let report = try await run(a)
        #expect(report.issues.isEmpty)
        #expect(try records("progress.json", "episodes").count == 1)
        #expect(try a.fixture.progress().count == 3)
    }

    @Test("numbers past what a double holds exactly are clamped, not trapped on")
    func hugeNumbers() async throws {
        let stamp = TestClock.start.canonical
        drive.write(
            folder, "progress.json",
            """
            {"schemaVersion": 1, "updatedAt": "\(stamp)", "generatedBy": "x/1", "removed": [],
             "episodes": [{"podcastId": "\(Self.show)", "episodeGuid": "ep-1", "changedAt": "\(stamp)",
               "positionSec": 1e300, "played": false}]}
            """)
        try await run(a)
        #expect(try a.progress(Self.episode)?.positionSec == 9_007_199_254_740_992)
    }

    @Test("syncing again after everything settled saves nothing, so no screen redraws")
    func settledSavesNothing() async throws {
        try a.follow(Self.show)
        try await a.saveProgress(Self.episode, 5)
        try await run(a, .firstConnect)
        try await run(b, .firstConnect)
        // Nor is what sync itself brought a change to send back.
        #expect(b.store.syncedChanges.count == 0)
        let rings = Counter()
        b.store.syncedChanges.listen { rings.add() }
        try await run(b)
        #expect(rings.count == 0)
        try await b.saveProgress(Self.episode, 6)
        #expect(rings.count == 1)
    }

    @Test("a bookmark, its note and its removal reach the other device")
    func bookmarks() async throws {
        func bookmark(_ device: Device, _ id: String) throws -> Bookmark? {
            try device.fixture.read { try $0.fetch(FetchDescriptor<Bookmark>()).first { $0.bookmarkID == id } }
        }
        let id = try await a.library.addBookmark(at: 754, in: Self.episode, note: "Wire")
        try await run(a, .firstConnect)
        let report = try await run(b, .firstConnect)
        #expect(report.addedHere.bookmarks == 1)
        let there = try #require(try bookmark(b, id))
        #expect(there.ref == Self.episode && there.positionSec == 754 && there.note == "Wire")
        #expect(there.createdAt == a.clock.now().millisecondsSinceEpoch)

        b.clock.advance(minutes: 1)
        try await b.library.setNote("Bent wire", ofBookmark: id)
        try await run(b)
        try await run(a)
        #expect(try bookmark(a, id)?.note == "Bent wire")

        a.clock.advance(minutes: 2)
        try await a.library.removeBookmark(id)
        try await run(a)
        try await run(b)
        #expect(try bookmark(b, id) == nil)
        #expect(try records("bookmarks.json", "removed").map { $0.string("id") } == [id])
    }

    @Test("what a newer Sonic wrote about a bookmark survives an edit here")
    func unknownBookmarkFields() async throws {
        let id = Self.other
        drive.write(
            folder, "bookmarks.json",
            """
            {"schemaVersion": 1, "updatedAt": "2026-12-19T10:00:00.000Z", "generatedBy": "sonic-android/9.0.0",
             "bookmarks": [{"id": "\(id)", "podcastId": "\(Self.show)", "episodeGuid": "ep-1", "positionSec": 5,
                            "changedAt": "2026-12-19T10:00:00.000Z", "colour": "coral"}],
             "removed": []}
            """)
        try await run(a, .firstConnect)
        a.clock.advance(minutes: 1)
        try await a.library.setNote("Wire", ofBookmark: id)
        try await run(a)
        let written = try #require(try records("bookmarks.json", "bookmarks").first)
        #expect(written.string("colour") == "coral" && written.string("note") == "Wire")
    }
}
