import Foundation
import SonicDrive
import SonicDriveTestSupport
import SonicModel
import SonicSignIn
import SwiftData
import Synchronization
import Testing

@testable import SonicLibrary

/// Google's permission, granted or not as the test says.
private final class FakeAccess: DriveAccess {
    private struct State {
        var client: OAuthClient? = OAuthClient(id: "1.apps.googleusercontent.com", secret: "s")
        var isSignedIn = false
        var signIns = 0
        var signOuts = 0
        var failure: (any Error)?
        var waits = false
    }

    private let state = Mutex(State())

    var signIns: Int { state.withLock { $0.signIns } }
    var signOuts: Int { state.withLock { $0.signOuts } }
    func forgetClient() { state.withLock { $0.client = nil } }
    /// Makes the next sign-ins fail; nil puts it right.
    func fail(with error: (any Error)?) { state.withLock { $0.failure = error } }
    /// The owner leaves Google's page open.
    func waitForever() { state.withLock { $0.waits = true } }

    func hasClient() async throws -> Bool { state.withLock { $0.client != nil } }
    func setClient(_ client: OAuthClient) async throws { state.withLock { $0.client = client } }

    func signIn() async throws {
        let (failure, waits) = state.withLock { state in
            state.signIns += 1
            return (state.failure, state.waits)
        }
        if waits { try await Task.sleep(for: .seconds(60)) }
        if let failure { throw failure }
        state.withLock { $0.isSignedIn = true }
    }

    func signOut() async {
        state.withLock { state in
            state.signOuts += 1
            state.isSignedIn = false
        }
    }

    func token() async throws -> String {
        guard state.withLock({ $0.isSignedIn }) else { throw DriveError.signInRequired() }
        return "token"
    }

    func invalidate(_ token: String) async {}
}

/// A Mac with its coordinator, over a Drive it may share with another.
@MainActor
private struct Mac {
    let device: Device
    let drive: InMemoryDrive
    let access = FakeAccess()
    let defaults: UserDefaults
    let sync: SyncCoordinator

    static func timing(quiet: Duration = .seconds(60)) -> SyncCoordinator.Timing {
        var timing = SyncCoordinator.Timing()
        timing.quiet = quiet
        timing.firstRetry = .seconds(60)
        timing.quitting = .milliseconds(300)
        return timing
    }

    init(_ drive: InMemoryDrive, timing: SyncCoordinator.Timing = timing()) throws {
        self.drive = drive
        device = try Device(drive)
        defaults = UserDefaults(suiteName: "sonic-sync-\(UUID().uuidString)")!
        sync = Self.coordinator(device, drive, access, defaults, timing)
    }

    static func coordinator(
        _ device: Device, _ drive: InMemoryDrive, _ access: FakeAccess, _ defaults: UserDefaults,
        _ timing: SyncCoordinator.Timing = timing()
    ) -> SyncCoordinator {
        SyncCoordinator(
            library: device.library, drive: drive, access: access, cache: device.cache,
            clock: CorrectedClock(base: device.clock), generatedBy: "sonic-mac/0.1.0", defaults: defaults,
            timing: timing)
    }

    func file(_ name: String) async throws -> String? {
        guard let folder = try await drive.findFolder(named: "Sonic") else { return nil }
        return drive.read(folder.id, name).map { String(decoding: $0, as: UTF8.self) }
    }
}

/// The phone's `SyncCoordinatorTest`, and what is the Mac's own.
@MainActor
@Suite("Drive sync's coordinator")
struct SyncCoordinatorTests {
    private let drive = InMemoryDrive()
    private let mac: Mac
    private let show = DriveSyncTests.show
    private let other = DriveSyncTests.other
    private let episode = DriveSyncTests.episode

    init() throws {
        mac = try Mac(drive)
    }

    private func until(_ condition: () async throws -> Bool) async throws {
        for _ in 0..<400 {
            if try await condition() { return }
            try await Task.sleep(for: .milliseconds(5))
        }
        Issue.record("the condition never held")
    }

    /// Drive's list as another device leaves it after unfollowing every show.
    private func unfollowedElsewhere() async throws {
        let folder = try #require(try await drive.findFolder(named: "Sonic"))
        let stamp = mac.device.clock.now().adding(milliseconds: 1).canonical
        drive.write(
            folder.id, "subscriptions.json",
            """
            {"schemaVersion": 1, "updatedAt": "\(stamp)", "generatedBy": "sonic-android/1.0", "podcasts": [],
             "removed": [{"id": "\(show)", "removedAt": "\(stamp)"}]}
            """)
        mac.device.clock.advance(minutes: 1)
    }

    // MARK: Connecting

    @Test("connecting signs in, creates the Sonic folder and uploads this Mac's library")
    func connect() async throws {
        try mac.device.follow(show)
        var cameBack = 0
        mac.sync.onSignedIn = { cameBack += 1 }

        #expect(await mac.sync.connect())

        #expect(mac.sync.state.isConnected)
        #expect(mac.sync.state.account == "owner@example.com")
        #expect(mac.sync.state.lastSyncAt != nil)
        #expect(try await mac.file("subscriptions.json")?.contains(show) == true)
        #expect(cameBack == 1)
        #expect(!mac.sync.isBusy)
    }

    @Test("without a Google client the file is asked for; a bad file says why; a good one connects")
    func clientFile() async throws {
        mac.access.forgetClient()
        #expect(await !mac.sync.connect())
        #expect(mac.access.signIns == 0)

        await mac.sync.connect(clientFile: Array("{}".utf8))
        #expect(mac.sync.connectError?.contains("not a Google client file") == true)
        #expect(!mac.sync.state.isConnected)

        let file = #"{"installed":{"client_id":"1.apps.googleusercontent.com","client_secret":"s"}}"#
        await mac.sync.connect(clientFile: Array(file.utf8))
        #expect(mac.sync.connectError == nil)
        #expect(mac.sync.state.isConnected)
    }

    @Test("a declined sign-in is shown and nothing is stored; giving up says nothing")
    func declined() async throws {
        mac.access.fail(with: SignInError("No."))
        #expect(await mac.sync.connect())
        #expect(mac.sync.connectError == "No.")
        #expect(mac.sync.state.folderID == nil)

        mac.access.fail(with: nil)
        mac.access.waitForever()
        let connecting = Task { await mac.sync.connect() }
        try await until { mac.sync.isSigningIn }
        #expect(mac.sync.connectError == nil)
        mac.sync.cancelSignIn()
        _ = await connecting.value
        #expect(!mac.sync.isSigningIn)
        #expect(mac.sync.connectError == nil)
        #expect(drive.calls.isEmpty)
    }

    @Test("a Mac with a library joining a folder with one is asked first, then merges")
    func firstMerge() async throws {
        let phone = try Mac(drive)
        try phone.device.follow(show)
        _ = await phone.sync.connect()
        try mac.device.follow(other)
        try await mac.device.library.setSaved(EpisodeRef(showID: other, guid: "ep"), true)

        _ = await mac.sync.connect()

        let asked = try #require(mac.sync.firstMerge)
        #expect(asked.addedHere == SyncCounts(shows: 1))
        #expect(asked.addedToDrive == SyncCounts(shows: 1, savedEpisodes: 1))
        #expect(try mac.device.fixture.shows().map(\.showID) == [other])  // nothing yet
        #expect(!mac.sync.state.isConnected)
        #expect(await mac.sync.sync(.manual) == .notConnected)

        await mac.sync.confirmFirstMerge()
        #expect(mac.sync.state.isConnected)
        #expect(Set(try mac.device.fixture.shows().map(\.showID)) == [show, other])
        // The new show's feed is asked for, though this test's network has none.
        try await until {
            mac.device.fixture.transport.requests.map(\.url) == ["https://feeds.example.com/\(show).xml"]
        }
    }

    @Test("turning the first merge down leaves both sides as they were")
    func firstMergeDeclined() async throws {
        let phone = try Mac(drive)
        try phone.device.follow(show)
        _ = await phone.sync.connect()
        let before = try await mac.file("subscriptions.json")
        try mac.device.follow(other)
        _ = await mac.sync.connect()
        #expect(mac.sync.firstMerge != nil)

        await mac.sync.cancelFirstMerge()

        #expect(mac.sync.firstMerge == nil)
        #expect(mac.sync.state.folderID == nil)
        #expect(try mac.device.fixture.shows().map(\.showID) == [other])
        #expect(try await mac.file("subscriptions.json") == before)
    }

    @Test("a connect cut short by quitting waits for the owner, then finishes without Google's page")
    func unfinished() async throws {
        try mac.device.follow(show)
        drive.before("list") { throw DriveError.unavailable("lost") }
        _ = await mac.sync.connect()
        #expect(mac.sync.connectError == "lost")
        #expect(mac.sync.isUnfinished)

        let reopened = Mac.coordinator(mac.device, drive, mac.access, mac.defaults)
        #expect(reopened.isUnfinished)
        #expect(await reopened.sync(.launch) == .notConnected)
        _ = await reopened.connect()
        #expect(reopened.state.isConnected)
        #expect(mac.access.signIns == 1)
    }

    @Test("disconnecting forgets the folder and the sign-in, keeps the library, and leaves Drive alone")
    func disconnect() async throws {
        try mac.device.follow(show)
        _ = await mac.sync.connect()
        await mac.sync.disconnect()

        #expect(mac.sync.state.folderID == nil)
        #expect(mac.access.signOuts == 1)
        #expect(try mac.device.fixture.shows().count == 1)
        #expect(try await mac.file("subscriptions.json") != nil)
        #expect(await mac.sync.sync(.manual) == .notConnected)

        // Back again: neither side would gain anything, so there is nothing to ask.
        _ = await mac.sync.connect()
        #expect(mac.sync.firstMerge == nil)
        #expect(mac.sync.state.isConnected)
    }

    // MARK: Failures

    @Test("a lapsed sign-in pauses sync until the owner signs in again, to the same folder, unasked")
    func lapsed() async throws {
        try mac.device.follow(show)
        _ = await mac.sync.connect()
        drive.failNext(with: .signInRequired("lapsed"))
        #expect(await mac.sync.sync(.activation) == .failed)
        #expect(mac.sync.state.problem == .signIn)
        #expect(mac.sync.state.isConnected)

        // Sonic does not keep trying on its own.
        drive.clearCalls()
        try await mac.device.library.setSaved(episode, true)
        #expect(await mac.sync.sync(.change) == .skipped)
        #expect(drive.calls.isEmpty)

        // Google still gives tokens (Drive refused them), yet the owner is asked again.
        _ = await mac.sync.connect()
        #expect(mac.access.signIns == 2)
        #expect(mac.sync.state.problem == nil)
        #expect(mac.sync.firstMerge == nil)
        #expect(try await mac.file("saved.json")?.contains("ep-1") == true)
    }

    @Test(
        "each refusal is named",
        arguments: [
            ("accessNotConfigured", SyncProblem.apiOff), ("storageQuotaExceeded", .driveFull),
            ("deleted_client", .clientRefused), ("somethingElse", .refused),
        ])
    func refusals(reason: String, problem: SyncProblem) async throws {
        _ = await mac.sync.connect()
        drive.failNext(with: .refused(status: 403, reason: reason, message: "in Google's words"))
        #expect(await mac.sync.sync(.manual) == .failed)
        #expect(mac.sync.state.problem == problem)
        #expect(mac.sync.state.problemDetail == "in Google's words")
        // A refused client needs its file again before anything else.
        #expect(await mac.sync.connect() == (problem != .clientRefused))
    }

    @Test("a lost network is tried again on its own")
    func retries() async throws {
        var timing = Mac.timing()
        timing.firstRetry = .milliseconds(20)
        let mac = try Mac(drive, timing: timing)
        _ = await mac.sync.connect()
        drive.failNext(with: .unavailable("offline"))
        #expect(await mac.sync.sync(.manual) == .failed)
        #expect(mac.sync.state.problem == .offline)
        try await until { mac.sync.state.problem == nil }
    }

    @Test("a folder put in the bin disconnects and says why; connecting starts a new one")
    func folderGone() async throws {
        try mac.device.follow(show)
        _ = await mac.sync.connect()
        let folder = try #require(try await drive.findFolder(named: "Sonic"))
        drive.bin(folder.id)
        #expect(await mac.sync.sync(.manual) == .failed)
        #expect(mac.sync.state.folderID == nil)
        #expect(mac.sync.state.problem == .folderGone)

        _ = await mac.sync.connect()
        #expect(mac.sync.state.problem == nil)
        #expect(try await mac.file("subscriptions.json")?.contains(show) == true)
    }

    // MARK: The owner's answers

    @Test("keeping my shows when Drive's list would empty the library puts them back")
    func keepShows() async throws {
        try mac.device.follow(show)
        _ = await mac.sync.connect()
        try await unfollowedElsewhere()
        await mac.sync.sync(.manual)
        #expect(mac.sync.state.issues == [.emptyLibrary(showsHere: 1)])

        await mac.sync.resolve(.emptyLibrary(showsHere: 1), accept: false)
        #expect(mac.sync.state.issues.isEmpty)
        #expect(try mac.device.fixture.shows().count == 1)
        #expect(try await mac.file("subscriptions.json")?.contains("\"podcasts\": [\n    {") == true)
    }

    @Test("accepting an empty list unfollows here")
    func acceptEmpty() async throws {
        try mac.device.follow(show)
        _ = await mac.sync.connect()
        try await unfollowedElsewhere()
        await mac.sync.sync(.manual)
        await mac.sync.resolve(.emptyLibrary(showsHere: 1), accept: true)
        #expect(mac.sync.state.issues.isEmpty)
        #expect(try mac.device.fixture.shows().isEmpty)
    }

    // MARK: When it syncs

    @Test("a write that changes nothing Drive carries costs no request; a real change is sent on its own")
    func changes() async throws {
        let mac = try Mac(drive, timing: Mac.timing(quiet: .milliseconds(20)))
        try mac.device.follow(show)
        _ = await mac.sync.connect()
        drive.clearCalls()
        try mac.device.changeShow(show) { $0.etag = "\"v9\"" }
        #expect(await mac.sync.sync(.change) == .skipped)
        #expect(drive.calls.isEmpty)

        try await mac.device.library.setSaved(episode, true)
        try await until { try await mac.file("saved.json")?.contains("ep-1") == true }
    }

    @Test("a change made while a sync uploads is not taken for sent")
    func changeDuringSync() async throws {
        _ = await mac.sync.connect()
        try await mac.device.saveProgress(episode, 100)
        let library = mac.device.library
        let ref = episode
        // The player pauses just as the older position is on its way up.
        drive.before("update:progress.json") {
            try await library.saveProgress(ref, positionSec: 160, durationSec: 3600, played: false)
        }
        #expect(await mac.sync.sync(.manual) == .synced)
        #expect(try await mac.file("progress.json")?.contains("\"positionSec\": 100") == true)

        #expect(await mac.sync.sync(.change) == .synced)
        #expect(try await mac.file("progress.json")?.contains("\"positionSec\": 160") == true)
        #expect(await mac.sync.sync(.change) == .skipped)
    }

    @Test("one sync runs at a time")
    func oneAtATime() async throws {
        _ = await mac.sync.connect()
        drive.before("list") { try await Task.sleep(for: .milliseconds(50)) }
        let first = Task { await mac.sync.sync(.manual) }
        try await until { mac.sync.isBusy }
        #expect(await mac.sync.sync(.manual) == .skipped)
        #expect(await first.value == .synced)
    }

    @Test("coming back to the front syncs only when the last attempt is a while ago")
    func activation() async throws {
        _ = await mac.sync.connect()
        drive.clearCalls()
        await mac.sync.becameActive()
        #expect(drive.calls.isEmpty)
        // Opened again: nothing tried yet.
        let reopened = Mac.coordinator(mac.device, drive, mac.access, mac.defaults)
        await reopened.becameActive()
        #expect(drive.calls == ["file", "list"])
    }

    @Test("quitting sends what has not been sent, and asks nothing when all was")
    func quitting() async throws {
        // Long enough for any machine: a sync cut short after its upload is not
        // known to have been sent, and quitting would rightly ask Drive again.
        var timing = Mac.timing()
        timing.quitting = .seconds(60)
        let mac = try Mac(drive, timing: timing)
        _ = await mac.sync.connect()
        try await mac.device.saveProgress(episode, 75)
        await mac.sync.prepareToQuit()
        #expect(try await mac.file("progress.json")?.contains("\"positionSec\": 75") == true)
        drive.clearCalls()
        await mac.sync.prepareToQuit()
        #expect(drive.calls.isEmpty)
    }

    @Test("quitting does not wait long for a Drive that does not answer, even behind another sync")
    func quittingHangs() async throws {
        _ = await mac.sync.connect()
        for isBehindAnother in [false, true] {
            // Every sync hangs: the one running, and the one quitting would start after it.
            drive.before("list") { [drive] in
                drive.before("list") { try await Task.sleep(for: .seconds(30)) }
                try await Task.sleep(for: .seconds(30))
            }
            if isBehindAnother {
                Task { await mac.sync.sync(.manual) }
                try await until { mac.sync.isBusy }
            }
            try await mac.device.saveProgress(episode, isBehindAnother ? 80 : 75)
            let took = await ContinuousClock().measure { await mac.sync.prepareToQuit() }
            #expect(took < .seconds(3))
            #expect(mac.sync.state.problem == nil)  // cut short is not a failure
        }
        drive.before("list") {}
        #expect(await mac.sync.sync(.launch) == .synced)
        #expect(try await mac.file("progress.json")?.contains("\"positionSec\": 80") == true)
    }

    @Test("Google's clock ahead moves the times changes are stamped with, across a restart")
    func clockOffset() async throws {
        let clock = CorrectedClock(base: mac.device.clock)
        drive.setClockOffset(90_000)
        let sync = SyncCoordinator(
            library: mac.device.library, drive: drive, access: mac.access, cache: mac.device.cache, clock: clock,
            generatedBy: "sonic-mac/0.1.0", defaults: mac.defaults)
        _ = await sync.connect()
        #expect(clock.offset == 90_000)

        let restarted = CorrectedClock(base: mac.device.clock)
        _ = SyncCoordinator(
            library: mac.device.library, drive: drive, access: mac.access, cache: mac.device.cache,
            clock: restarted, generatedBy: "sonic-mac/0.1.0", defaults: mac.defaults)
        #expect(restarted.offset == 90_000)
    }

    @Test("the player is told after every sync, and a check for new episodes syncs first")
    func hooks() async throws {
        _ = await mac.sync.connect()
        var synced = 0
        mac.sync.onSynced = { synced += 1 }
        let refresher = Refresher(library: mac.device.library, defaults: mac.defaults)
        refresher.beforeCheck = { await mac.sync.sync(.refresh) }
        await refresher.refreshAll()
        #expect(synced == 1)
    }

    @Test("when a sync brings shows, it is told once their feeds were read")
    func showsRead() async throws {
        let first = try Mac(drive)
        try first.device.follow(show)
        _ = await first.sync.connect()
        mac.device.fixture.transport.serve("https://feeds.example.com/\(show).xml", rss(items: [Item("a")]))
        var episodes: [Int] = []
        mac.sync.onShowsRead = {
            let context = ModelContext(mac.device.fixture.container)
            episodes.append((try? context.fetchCount(FetchDescriptor<Episode>())) ?? 0)
        }
        _ = await mac.sync.connect()
        try await until { episodes.count == 1 }
        #expect(episodes == [1])
        await mac.sync.sync(.manual)
        #expect(episodes.count == 1, "nothing new to read")
    }

    @Test("issues and problems survive a restart")
    func persistence() throws {
        var state = SyncState()
        state.connect(folderID: "f", account: "a@example.com")
        state.issues = [
            .newer(file: "playlists.json"), .unreadable(file: "saved.json", reason: "not JSON"),
            .emptyLibrary(showsHere: 3), .cannotWrite(file: "progress.json", reason: "bad"),
        ]
        state.failed(DriveError.signInRequired())
        let copy = try JSONDecoder().decode(SyncState.self, from: JSONEncoder().encode(state))
        #expect(copy == state)
    }
}
