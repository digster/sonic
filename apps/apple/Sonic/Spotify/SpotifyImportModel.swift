import AppKit
import Foundation
import Observation
import SonicDirectory
import SonicLibrary
import SonicModel
import SonicSpotify

/// The Spotify import's window, from the client id to the result: which page it
/// shows, and signing in. What happens after that is `SpotifyImport`'s.
///
/// It lives in `AppModel`, not in the window, so closing the window in the middle
/// of a review loses nothing.
@MainActor
@Observable
final class SpotifyImportModel {
    /// The import window's id, for `openWindow`.
    static let window = "spotify-import"

    enum Stage {
        /// What to bring over, and the client id when there is none.
        case start
        /// The owner is at Spotify's page in the browser.
        case signingIn
        case session(SpotifyImport)
    }

    private(set) var stage = Stage.start
    /// What to bring over.
    var options = SpotifyImport.Options()
    /// Why the last step did not work, written to be shown.
    private(set) var problem: String?
    /// Whether a client id was saved. Kept beside it, so that Settings can tell
    /// without asking the Keychain, which may ask the owner.
    private(set) var hasClientID: Bool

    private let clients: SpotifyClientStore
    private let defaults: UserDefaults
    private let signIn: @Sendable (String) async throws -> String
    private let makeSession: @MainActor (String, SpotifyImport.Options) -> SpotifyImport
    @ObservationIgnored private var signingIn: Task<Void, Never>?

    private static let hasClientIDKey = "spotifyClientSaved"

    /// `signIn` turns a client id into an access token, and `makeSession` starts an
    /// import with it.
    init(
        clients: SpotifyClientStore, defaults: UserDefaults,
        signIn: @escaping @Sendable (String) async throws -> String,
        makeSession: @escaping @MainActor (String, SpotifyImport.Options) -> SpotifyImport
    ) {
        self.clients = clients
        self.defaults = defaults
        self.signIn = signIn
        self.makeSession = makeSession
        hasClientID = defaults.bool(forKey: Self.hasClientIDKey)
    }

    /// The app's own: the Keychain, Spotify's page in the default browser, and the
    /// directory the search field asks too, so both keep to its limit together.
    static func live(library: Library, directory: any PodcastDirectory, defaults: UserDefaults) -> SpotifyImportModel {
        let signIn = SpotifySignIn { page in await MainActor.run { NSWorkspace.shared.open(page) } }
        return SpotifyImportModel(
            clients: SpotifyClientStore(), defaults: defaults, signIn: { try await signIn.token(clientID: $0) }
        ) { token, options in
            SpotifyImport(
                spotify: SpotifyClient(token: token), directory: directory, library: library, options: options)
        }
    }

    /// One that never reaches Spotify, for tests and previews.
    static func offline(library: Library) -> SpotifyImportModel {
        SpotifyImportModel(
            clients: .inMemory(), defaults: UserDefaults(suiteName: "sonic-offline-\(UUID().uuidString)") ?? .standard,
            signIn: { _ in throw SpotifyError(.offline, "Offline.") }
        ) { token, options in
            SpotifyImport(
                spotify: SpotifyClient(token: token), directory: ItunesDirectory(), library: library, options: options)
        }
    }

    // MARK: - The client id

    /// Keeps the client id the owner typed. Returns why not, or nil.
    func saveClientID(_ text: String) async -> String? {
        guard let id = SpotifyClientID.cleaned(text) else {
            return "A client ID is 32 letters and digits. Copy it from your Spotify app’s settings."
        }
        do {
            try await clients.save(id)
        } catch {
            return Self.message(for: error)
        }
        setHasClientID(true)
        problem = nil
        return nil
    }

    private func setHasClientID(_ value: Bool) {
        hasClientID = value
        defaults.set(value, forKey: Self.hasClientIDKey)
    }

    // MARK: - The steps

    /// Signs in to Spotify in the browser, then reads the library.
    func begin() {
        signingIn?.cancel()
        problem = nil
        stage = .signingIn
        signingIn = Task {
            do {
                guard let id = try await clients.read() else {
                    // Gone from the Keychain since it was saved.
                    setHasClientID(false)
                    stage = .start
                    return
                }
                let token = try await signIn(id)
                try Task.checkCancellation()
                let session = makeSession(token, options)
                stage = .session(session)
                session.start()
                NSApp.activate()
            } catch {
                guard !Task.isCancelled else { return }
                SonicLog.spotify.notice("sign-in failed: \(String(describing: error), privacy: .public)")
                problem = Self.message(for: error)
                stage = .start
            }
        }
    }

    /// Stops the sign-in or the review and goes back to the first page.
    func startOver() {
        signingIn?.cancel()
        if case .session(let session) = stage { session.cancel() }
        problem = nil
        stage = .start
    }

    /// The window has closed: a finished import is done with, anything else stays.
    func windowClosed() {
        if case .session(let session) = stage, case .finished = session.phase { startOver() }
    }

    private static func message(for error: any Error) -> String {
        (error as? SpotifyError)?.message ?? error.localizedDescription
    }
}
