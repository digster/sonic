import Foundation
import Observation
import SonicLibrary
import SonicModel
import SonicSignIn

/// Saves on Spotify what is saved in Sonic, and follows there what is followed here: the
/// setting, its sign-in, and the sending.
///
/// Turning it on asks the owner in their browser, once. From then on `send` looks up on
/// Spotify every episode saved since, and every show followed, and puts it in the library
/// there. What was there before stays as it is, and nothing is ever removed: an episode taken
/// out of Saved, or a show no longer followed, is still the owner's on Spotify.
///
/// A failure that may pass is tried again with growing waits, and never before Spotify's own.
@MainActor
@Observable
public final class SpotifySaves {
    private struct State: Codable, Equatable {
        /// What is saved or followed from this moment on is sent, in the library's time; nil while turned off.
        var since: Int64?
        /// The sign-in has ended, and only the owner can put that right.
        var needsSignIn = false
    }

    /// Something Spotify is to be told of.
    private enum Unsent {
        case episode(UnsentSave)
        case show(UnsentFollow)
    }

    /// The waits after failures.
    private static let firstRetry: Duration = .seconds(300)
    private static let longestRetry: Duration = .seconds(3600)
    private static let stateKey = "spotify.saves"

    private var state: State {
        didSet { if state != oldValue { defaults.set(try? JSONEncoder().encode(state), forKey: Self.stateKey) } }
    }
    public var isOn: Bool { state.since != nil }
    public var needsSignIn: Bool { isOn && state.needsSignIn }
    /// Spotify's page is open in the browser, waiting for the owner.
    public private(set) var isSigningIn = false
    /// Why the last step did not work, written to be shown. Being offline is no problem: it passes.
    public private(set) var problem: String?
    public var isSending: Bool { sending != nil }

    /// Runs when the owner is done at Spotify's page (Sonic comes back to the front).
    @ObservationIgnored public var onSignedIn: (@MainActor () -> Void)?

    private let library: Library
    private let clients: SpotifyClientStore
    private let access: SpotifyAccess
    private let spotify: SpotifyClient
    private let defaults: UserDefaults
    private let sleep: @Sendable (Duration) async throws -> Void

    private var sending: Task<Void, Never>?
    /// Something was saved while a sending was under way, which may have missed it.
    @ObservationIgnored private var hasMore = false
    @ObservationIgnored private var signingIn: Task<Void, Never>?
    /// The next attempt after a failure; until it runs, nothing else is sent.
    @ObservationIgnored private var retry: Task<Void, Never>?
    @ObservationIgnored private var retryDelay: Duration?

    /// Saves with a sign-in kept in the Keychain, made with the client id in `clients`.
    public convenience init(
        library: Library, clients: SpotifyClientStore, signIn: SpotifySignIn, defaults: UserDefaults
    ) {
        let access = SpotifyAccess(signIn: signIn, secrets: KeychainSecretStore.spotifySaves)
        self.init(
            library: library, clients: clients, access: access, spotify: SpotifyClient(tokens: access),
            defaults: defaults)
    }

    /// One that keeps nothing and is never turned on, for tests and previews of other things.
    public static func offline(library: Library) -> SpotifySaves {
        let access = SpotifyAccess(signIn: SpotifySignIn { _ in false }, secrets: MemorySecrets())
        return SpotifySaves(
            library: library, clients: .inMemory(), access: access, spotify: SpotifyClient(tokens: access),
            defaults: UserDefaults(suiteName: "sonic-offline-\(UUID().uuidString)") ?? .standard)
    }

    init(
        library: Library, clients: SpotifyClientStore, access: SpotifyAccess, spotify: SpotifyClient,
        defaults: UserDefaults,
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    ) {
        self.library = library
        self.clients = clients
        self.access = access
        self.spotify = spotify
        self.defaults = defaults
        self.sleep = sleep
        state =
            defaults.data(forKey: Self.stateKey).flatMap { try? JSONDecoder().decode(State.self, from: $0) } ?? State()
    }

    // MARK: - On and off

    /// Asks the owner in their browser, and sends what is saved from then on. When the
    /// sign-in has ended this makes a new one, and what was saved meanwhile goes too.
    public func turnOn() {
        guard !isSigningIn, !isOn || needsSignIn else { return }
        problem = nil
        isSigningIn = true
        signingIn = Task {
            do {
                guard let clientID = try await clients.read() else {
                    throw SpotifyError(.signIn, "Set up the client ID first.")
                }
                try await access.signIn(clientID: clientID)
                try Task.checkCancellation()
                state = State(since: state.since ?? library.timeOfSaving)
                isSigningIn = false
                onSignedIn?()
                forgetFailures()
                await send()
            } catch {
                isSigningIn = false
                guard !Task.isCancelled else { return }
                SonicLog.spotify.notice("sign-in failed: \(String(describing: error), privacy: .public)")
                problem = Self.message(for: error)
            }
        }
    }

    /// The owner gave up at Spotify's page.
    public func cancelSignIn() {
        signingIn?.cancel()
    }

    /// Stops sending and forgets the sign-in. What was saved on Spotify stays there.
    public func turnOff() async {
        signingIn?.cancel()
        state = State()
        problem = nil
        forgetFailures()
        sending?.cancel()
        // It may be renewing the sign-in, which would put it back.
        await sending?.value
        await access.signOut()
        try? await library.forgetSpotifySaves()
    }

    // MARK: - Sending

    /// Sends what was saved or followed and not yet sent. Costs Spotify nothing when there is
    /// none, so it is called after every save, follow, sync and check for new episodes.
    public func send() async {
        guard isOn, !needsSignIn, retry == nil else { return }
        guard sending == nil else {
            hasMore = true
            return
        }
        // A task of its own, so that a caller that goes away does not cut it short.
        let task = Task {
            repeat {
                hasMore = false
                await sendOnce()
            } while hasMore && retry == nil && isOn && !needsSignIn && !Task.isCancelled
            sending = nil
        }
        sending = task
        await task.value
    }

    private func sendOnce() async {
        guard let since = state.since else { return }
        do {
            // Episodes first: an imported list can hold hundreds of shows.
            let episodes = try await library.unsentSaves(since: since).map(Unsent.episode)
            var waiting = try await episodes + library.unsentFollows(since: since).map(Unsent.show)
            while !waiting.isEmpty {
                try await send(Array(waiting.prefix(SpotifyClient.savedAtOnce)))
                waiting.removeFirst(min(waiting.count, SpotifyClient.savedAtOnce))
            }
            problem = nil
            retryDelay = nil
        } catch {
            guard !Task.isCancelled else { return }
            failed(error)
        }
    }

    /// Looks each one up, then saves in one request those that were found, also when
    /// Spotify stopped answering halfway: they are not looked up again.
    private func send(_ batch: [Unsent]) async throws {
        var results: [SpotifySaveResult] = []
        var found: [String] = []
        var failure: (any Error)?
        for unsent in batch {
            do {
                switch unsent {
                case .episode(let save):
                    let id = try await lookUp("\(save.ref)") { try await spotify.find(save) }
                    results.append(SpotifySaveResult(ref: save.ref, spotifyID: id))
                    if let id { found.append("spotify:episode:\(id)") }
                case .show(let follow):
                    let id = try await lookUp("show \(follow.showID)") { try await spotify.find(follow) }
                    results.append(SpotifySaveResult(showID: follow.showID, spotifyID: id))
                    if let id { found.append("spotify:show:\(id)") }
                }
            } catch {
                failure = error
                break
            }
        }
        try Task.checkCancellation()
        if !found.isEmpty { try await spotify.save(found) }
        try await library.record(results)
        if let failure { throw failure }
    }

    private func lookUp(_ name: String, _ find: () async throws -> String?) async throws -> String? {
        do {
            let id = try await find()
            if id == nil { SonicLog.spotify.notice("\(name) was not found on Spotify") }
            return id
        } catch let error as SpotifyError where error.kind == .unreadable {
            // One answer Sonic cannot read must not hold up everything after it.
            SonicLog.spotify.error("an answer about \(name) could not be read")
            return nil
        }
    }

    private func failed(_ error: any Error) {
        SonicLog.spotify.warning("could not save on Spotify: \(String(describing: error), privacy: .public)")
        let known = error as? SpotifyError
        problem = known?.kind == .offline ? nil : Self.message(for: error)
        if known?.kind == .signIn {
            state.needsSignIn = true
            return
        }
        let delay = min(retryDelay.map { $0 * 2 } ?? Self.firstRetry, Self.longestRetry)
        retryDelay = delay
        let wait = max(delay, .seconds(known?.retryAfterSeconds ?? 0))
        retry = Task { [weak self, sleep] in
            guard (try? await sleep(wait)) != nil, !Task.isCancelled else { return }
            self?.retry = nil
            await self?.send()
        }
    }

    private func forgetFailures() {
        retry?.cancel()
        retry = nil
        retryDelay = nil
    }

    private static func message(for error: any Error) -> String {
        (error as? SpotifyError)?.message ?? error.localizedDescription
    }
}
