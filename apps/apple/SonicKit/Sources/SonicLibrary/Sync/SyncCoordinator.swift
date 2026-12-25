import Foundation
import Observation
import SonicDrive
import SonicModel
import SonicSignIn
import SonicSync

/// Drive sync for the app: connecting, every sync whatever asked for it, the
/// owner's answers to what sync cannot settle, and disconnecting. The phone's
/// `SyncCoordinator`.
///
/// One run at a time: a sync asked for while one runs is dropped (what changed
/// meanwhile goes in one more, shortly after). Only the owner starts the first
/// merge with a folder. After that, sync runs when Sonic opens and when it comes
/// back to the front, before every check for new episodes, and `Timing.quiet`
/// after a change, which while listening means shortly after a pause. A failure
/// that may pass is tried again with growing waits.
///
/// Nothing syncs for a Mac app that has quit, as WorkManager does on the phone,
/// so quitting sends what has not been sent (`prepareToQuit`).
@MainActor
@Observable
public final class SyncCoordinator {
    /// What asked for a sync.
    public enum Trigger: String, Sendable {
        /// Sonic opened.
        case launch
        /// Sonic came back to the front.
        case activation
        /// A check for new episodes is about to start.
        case refresh
        /// Something changed here.
        case change
        /// An earlier attempt failed.
        case retry
        /// The owner asked.
        case manual

        /// Worth trying although only the owner can put the last problem right.
        var isAttended: Bool { self == .manual || self == .launch }
    }

    public enum Outcome: Sendable, Equatable {
        case synced, skipped, notConnected, failed
    }

    /// How long sync waits for things; tests make it short.
    public struct Timing: Sendable {
        /// How long the library stays unchanged before a change is sent.
        public var quiet: Duration = .seconds(30)
        /// The wait after a first failure; it doubles up to `longestRetry`.
        public var firstRetry: Duration = .seconds(60)
        public var longestRetry: Duration = .seconds(3600)
        /// Coming back to the front syncs when the last attempt is older than this.
        public var staleAfter: Duration = .seconds(300)
        /// How long quitting may wait for the last changes to be sent.
        public var quitting: Duration = .seconds(5)

        public init() {}
    }

    /// The folder in the owner's Drive (plan, "The Drive folder").
    static let folderName = "Sonic"
    private static let stateKey = "drive.sync"

    public private(set) var state: SyncState {
        didSet { if state != oldValue { save(state) } }
    }
    /// Google's page is open in the browser, waiting for the owner.
    public private(set) var isSigningIn = false
    /// Connecting to a folder that already holds a library, from a Mac that has
    /// one too, when the merge would add to either side: what it would add,
    /// waiting for the owner to agree (plan, "What a device does when it first
    /// connects"). When neither side would gain anything there is no question.
    public private(set) var firstMerge: SyncReport?
    /// Why connecting failed, until the next attempt.
    public private(set) var connectError: String?

    /// Connecting or syncing now.
    public var isBusy: Bool { running != nil }
    /// A folder is chosen but the first merge has not run (Sonic quit halfway):
    /// the owner has to finish connecting.
    public var isUnfinished: Bool {
        state.folderID != nil && !state.firstSyncDone && firstMerge == nil && !isBusy && !isSigningIn
    }

    /// Runs after every sync that finished (the player moves to synced places).
    @ObservationIgnored public var onSynced: (@MainActor () async -> Void)?
    /// Runs once the feeds of shows that a sync brought have been read.
    @ObservationIgnored public var onShowsRead: (@MainActor () async -> Void)?
    /// Runs when the owner is done at Google's page (Sonic comes back to the front).
    @ObservationIgnored public var onSignedIn: (@MainActor () -> Void)?

    private let library: Library
    private let engine: DriveSync
    private let drive: any DriveAPI
    private let access: any DriveAccess
    private let cache: SyncCache
    private let clock: CorrectedClock
    private let defaults: UserDefaults
    private let timing: Timing

    /// The connect or sync under way.
    private var running: Task<Outcome, Never>?
    @ObservationIgnored private var signingIn: Task<Void, any Error>?
    @ObservationIgnored private var pendingChange: Task<Void, Never>?
    @ObservationIgnored private var pendingRetry: Task<Void, Never>?
    @ObservationIgnored private var retryDelay: Duration?
    @ObservationIgnored private var lastAttempt: ContinuousClock.Instant?
    /// The owner's answers for the next sync.
    @ObservationIgnored private var approvals: Set<SyncApproval> = []

    /// `clock` is the one `library` stamps its changes with, so that correcting
    /// it by Google's time reaches them.
    public init(
        library: Library, drive: any DriveAPI, access: any DriveAccess, cache: SyncCache, clock: CorrectedClock,
        generatedBy: String, defaults: UserDefaults = .standard, timing: Timing = Timing()
    ) {
        self.library = library
        self.drive = drive
        self.access = access
        self.cache = cache
        self.clock = clock
        self.defaults = defaults
        self.timing = timing
        engine = DriveSync(library: library, drive: drive, cache: cache, clock: clock, generatedBy: generatedBy)
        state =
            defaults.data(forKey: Self.stateKey).flatMap { try? JSONDecoder().decode(SyncState.self, from: $0) }
            ?? SyncState()
        clock.setServerOffset(state.clockOffset)
        library.store.syncedChanges.listen { [weak self] in
            Task { @MainActor in self?.changed() }
        }
    }

    private func save(_ state: SyncState) {
        defaults.set(try? JSONEncoder().encode(state), forKey: Self.stateKey)
    }

    // MARK: - Syncing

    /// One sync with the connected folder; does nothing when Drive is not connected.
    @discardableResult
    public func sync(_ trigger: Trigger) async -> Outcome {
        guard state.isConnected, let folderID = state.folderID else { return .notConnected }
        if let problem = state.problem, problem.needsOwner, !trigger.isAttended { return .skipped }
        // A change that left nothing new for Drive (a feed's bookkeeping) needs no
        // request, nor a spinner in Settings.
        if trigger == .change, state.problem == nil, await !hasUnsentChanges() { return .skipped }
        guard !isBusy, !isSigningIn else {
            SonicLog.sync.debug("sync (\(trigger.rawValue, privacy: .public)) skipped: one is running")
            return .skipped
        }
        return await exclusively { [self] in
            SonicLog.sync.info("sync (\(trigger.rawValue, privacy: .public))")
            return await run(folderID, mode: .sync, trigger)
        }
    }

    /// A transcript that another device made, from Drive; nil when it has none.
    public func madeTranscript(of ref: EpisodeRef) async throws -> [TranscriptParagraph]? {
        guard state.isConnected, let folderID = state.folderID else { return nil }
        return try await engine.fetchTranscript(of: ref, folderID: folderID)
    }

    /// Sonic came back to the front: a Mac app stays open for days, so this
    /// stands in for the phone's sync on opening.
    public func becameActive() async {
        if let lastAttempt, lastAttempt.duration(to: .now) < timing.staleAfter { return }
        await sync(.activation)
    }

    /// Sends what has not been sent, for as long as `Timing.quitting` allows. A
    /// sync cut short is repeated when Sonic next opens.
    public func prepareToQuit() async {
        pendingChange?.cancel()
        pendingRetry?.cancel()
        signingIn?.cancel()
        guard state.isConnected else { return }
        let deadline = ContinuousClock.now + timing.quitting
        let limit = Task {
            try await Task.sleep(until: deadline, clock: .continuous)
            SonicLog.sync.warning("quitting before the last changes were sent")
            running?.cancel()
        }
        defer { limit.cancel() }
        _ = await running?.value
        // The one running may have started before the last change.
        if ContinuousClock.now < deadline { await sync(.change) }
    }

    /// Something Drive may carry changed here.
    private func changed() {
        guard state.isConnected else { return }
        schedule(&pendingChange, after: timing.quiet, .change)
    }

    private func hasUnsentChanges() async -> Bool {
        guard let fingerprint = state.fingerprint else { return true }
        return (try? await library.store.syncFingerprint()) != fingerprint
    }

    private func schedule(_ pending: inout Task<Void, Never>?, after delay: Duration, _ trigger: Trigger) {
        pending?.cancel()
        pending = Task { [weak self] in
            guard (try? await Task.sleep(for: delay)) != nil else { return }
            _ = await self?.sync(trigger)
        }
    }

    /// Runs `body` once whatever is running has finished. It is a task of its
    /// own, so a caller that goes away does not cancel it halfway.
    private func exclusively(_ body: @escaping @MainActor () async -> Outcome) async -> Outcome {
        while let running { _ = await running.value }
        let task = Task {
            defer { running = nil }
            return await body()
        }
        running = task
        return await task.value
    }

    /// Runs the engine and records the outcome. Called only inside `exclusively`.
    private func run(_ folderID: String, mode: MergeMode, _ trigger: Trigger) async -> Outcome {
        let taken = approvals
        let bell = library.store.syncedChanges
        let changesBefore = bell.count
        lastAttempt = .now
        pendingRetry?.cancel()
        do {
            let report = try await engine.sync(folderID: folderID, mode: mode, approvals: taken)
            approvals.subtract(taken)
            let offset = drive.serverClockOffset()
            clock.setServerOffset(offset)
            // Counted after the fingerprint is taken: a change made during the
            // sync may not have been sent, and must not pass for one that was.
            let fingerprint = try? await library.store.syncFingerprint()
            let hasChangedSince = bell.count != changesBefore || report.deferred > 0
            var next = state
            next.firstSyncDone = true
            next.lastSyncAt = Date()
            next.problem = nil
            next.problemDetail = nil
            next.issues = report.issues
            next.clockOffset = offset ?? next.clockOffset
            next.fingerprint = hasChangedSince ? nil : fingerprint
            state = next
            retryDelay = nil
            if hasChangedSince { schedule(&pendingChange, after: timing.quiet, .change) }
            // A check for new episodes that follows reads every show anyway.
            if trigger != .refresh, !report.toRefresh.isEmpty {
                let library = library
                Task {
                    _ = await library.refresh(report.toRefresh)
                    await onShowsRead?()
                }
            }
            await onSynced?()
            return .synced
        } catch is CancellationError {
            SonicLog.sync.info("sync stopped halfway; the next one repeats it")
            return .skipped
        } catch is SyncFolderGone {
            SonicLog.sync.warning("sync stopped: the Sonic folder is gone or in the bin")
            state.disconnect(.folderGone)
            await cache.clear()
            return .failed
        } catch {
            SonicLog.sync.warning("sync failed: \(String(describing: error), privacy: .public)")
            state.failed(error)
            if let error = error as? DriveError, error.isRetryable { retryLater(error) }
            return .failed
        }
    }

    private func retryLater(_ error: DriveError) {
        var delay = min(retryDelay.map { $0 * 2 } ?? timing.firstRetry, timing.longestRetry)
        retryDelay = delay
        if case .rateLimited(let seconds?) = error { delay = max(delay, .seconds(seconds)) }
        schedule(&pendingRetry, after: delay, .retry)
    }

    // MARK: - Connecting

    /// Connects Drive, finishes a connect that was cut short, or signs in again.
    /// The browser opens only when the sign-in this Mac holds does not work.
    /// Returns false when Sonic has no Google client yet and needs its file first.
    public func connect() async -> Bool {
        guard !isSigningIn else { return true }
        connectError = nil
        do {
            guard try await access.hasClient(), state.problem != .clientRefused else { return false }
        } catch {
            connectError = Self.describe(error)
            return true
        }
        await signInAndConnect()
        return true
    }

    /// Takes the owner's Google client file, then connects with it.
    public func connect(clientFile: [UInt8]) async {
        guard !isSigningIn else { return }
        connectError = nil
        do {
            try await access.setClient(try OAuthClient(file: clientFile))
        } catch {
            connectError = Self.describe(error)
            return
        }
        await signInAndConnect()
    }

    /// The owner gave up at Google's page.
    public func cancelSignIn() {
        signingIn?.cancel()
    }

    private func signInAndConnect() async {
        do {
            if await needsSignIn() {
                let task = Task { try await access.signIn() }
                signingIn = task
                isSigningIn = true
                defer {
                    signingIn = nil
                    isSigningIn = false
                }
                try await task.value
                onSignedIn?()
            }
        } catch is CancellationError {
            return
        } catch {
            connectError = Self.describe(error)
            return
        }
        _ = await exclusively { [self] in await connectFolder() }
    }

    /// Whether the owner has to go to Google: there is no sign-in, or Drive refused the one there is.
    private func needsSignIn() async -> Bool {
        if state.problem == .signIn || state.problem == .clientRefused { return true }
        do {
            _ = try await access.token()
            return false
        } catch DriveError.signInRequired {
            return true
        } catch {
            return false  // Offline, say: connecting reports it.
        }
    }

    /// Finds or makes the Sonic folder, then merges, asking first when both sides have a library.
    private func connectFolder() async -> Outcome {
        do {
            let account = try await drive.accountEmail()
            let folder: DriveFile
            if let found = try await drive.findFolder(named: Self.folderName) {
                folder = found
            } else {
                folder = try await drive.createFolder(named: Self.folderName)
                SonicLog.sync.info("created the Sonic folder")
            }
            let wasConnected = state.isConnected && state.folderID == folder.id
            if state.folderID != folder.id { await cache.clear() }
            state.connect(folderID: folder.id, account: account)
            // Signing in again to the folder already in use: no first merge.
            if wasConnected { return await run(folder.id, mode: .sync, .manual) }

            let preview = try await engine.preview(folderID: folder.id)
            // Ask only when both sides hold a library and the merge would add to one of
            // them; reconnecting to a folder that already matches this Mac has nothing to ask.
            if preview.deviceHadData, preview.driveHadData,
                preview.addedHere.total + preview.addedToDrive.total > 0
            {
                SonicLog.sync.info("first connect: both sides have a library; asking the owner")
                firstMerge = preview
                return .skipped
            }
            return await run(folder.id, mode: .firstConnect, .manual)
        } catch is CancellationError {
            return .skipped
        } catch {
            SonicLog.sync.warning("connecting Drive failed: \(String(describing: error), privacy: .public)")
            connectError = Self.describe(error)
            return .failed
        }
    }

    /// The owner agreed to the first merge `firstMerge` described.
    public func confirmFirstMerge() async {
        guard firstMerge != nil, let folderID = state.folderID else { return }
        firstMerge = nil
        _ = await exclusively { [self] in await run(folderID, mode: .firstConnect, .manual) }
    }

    /// The owner turned the first merge down: nothing changes on either side, and Drive stays disconnected.
    public func cancelFirstMerge() async {
        firstMerge = nil
        await disconnect()
    }

    /// The owner's answer to an issue: `accept` applies Drive's change (an empty
    /// list) or replaces an unreadable file with this Mac's copy; declining an
    /// empty list keeps this Mac's shows and puts them back on Drive. Sync runs
    /// at once with the answer.
    public func resolve(_ issue: SyncIssue, accept: Bool) async {
        switch issue {
        case .emptyLibrary:
            if accept {
                approvals.insert(.emptyLibrary)
            } else {
                try? await library.store.restampShows(now: clock.now().millisecondsSinceEpoch)
            }
        case .unreadable(let file, _):
            if accept { approvals.insert(.replaceUnreadable(file: file)) }
        case .newer, .cannotWrite:
            break  // Nothing to answer: an update of Sonic settles these.
        }
        // One already running did not have the answer.
        while let running { _ = await running.value }
        await sync(.manual)
    }

    /// Stops syncing: forgets the folder, the cached copies and this Mac's Google
    /// sign-in. The library stays here and in Drive, and other devices stay connected.
    public func disconnect() async {
        pendingChange?.cancel()
        pendingRetry?.cancel()
        signingIn?.cancel()
        running?.cancel()
        _ = await exclusively { [self] in
            state.disconnect()
            approvals = []
            firstMerge = nil
            connectError = nil
            await cache.clear()
            await access.signOut()
            SonicLog.sync.info("Drive disconnected")
            return .skipped
        }
    }

    /// A failure in words for the owner.
    private static func describe(_ error: any Error) -> String {
        switch error {
        case let error as SignInError: error.message
        case let error as OAuthClient.FileError: error.message
        case let error as DriveError: error.description
        default: error.localizedDescription
        }
    }
}
