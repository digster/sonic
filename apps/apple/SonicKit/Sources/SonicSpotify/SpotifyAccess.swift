import Foundation
import SonicModel
import SonicSignIn

/// The owner's lasting permission to save to their Spotify library: a sign-in kept in the
/// Keychain, and the access tokens it gives, which last an hour and stay in memory.
///
/// It is a Keychain item of its own, beside the client id's: read when there is something
/// to send, not each time Sonic opens. Spotify ends a sign-in after six months, and the
/// owner then signs in again.
actor SpotifyAccess: SpotifyTokens {
    private struct Credentials: Codable {
        /// The app the sign-in was made with; another one's renewals would be refused.
        let clientID: String
        var refreshToken: String
    }

    /// A token this close to its end is replaced before it is used.
    private static let expiryMargin: Duration = .seconds(60)

    private let signIn: SpotifySignIn
    private let secrets: any SecretStore
    private let clock = ContinuousClock()

    /// Nil until read from `secrets`.
    private var credentials: Credentials?
    private var access: (token: String, expiresAt: ContinuousClock.Instant)?
    /// The renewal under way, shared by every request that needs a token meanwhile: a
    /// refresh token works once, and a second renewal with it would end the sign-in.
    private var renewal: Task<String, any Error>?

    init(signIn: SpotifySignIn, secrets: any SecretStore) {
        self.signIn = signIn
        self.secrets = secrets
    }

    /// Asks the owner in their browser; returns once they have agreed.
    func signIn(clientID: String) async throws {
        let grant = try await signIn.signIn(clientID: clientID, for: .save)
        guard let refreshToken = grant.refreshToken else {
            throw SpotifyError(.signIn, "Spotify sent no lasting sign-in. Try again.")
        }
        let new = Credentials(clientID: clientID, refreshToken: refreshToken)
        try await keep(new)
        credentials = new
        use(grant)
    }

    /// Forgets the sign-in. Spotify keeps the permission until the owner takes it back there.
    func signOut() async {
        credentials = nil
        access = nil
        try? await secrets.delete()
    }

    func token() async throws -> String {
        if let access, clock.now + Self.expiryMargin < access.expiresAt { return access.token }
        if let renewal { return try await renewal.value }
        let task = Task { try await renew() }
        renewal = task
        defer { renewal = nil }
        return try await task.value
    }

    func refused(_ token: String) {
        if access?.token == token { access = nil }
    }

    private func renew() async throws -> String {
        guard var current = try await stored() else {
            throw SpotifyError(.signIn, "Sign in to Spotify to save episodes there.")
        }
        let grant = try await signIn.renew(clientID: current.clientID, refreshToken: current.refreshToken)
        if let next = grant.refreshToken {
            // The one before has stopped working, so this one is used even if it cannot be kept.
            current.refreshToken = next
            credentials = current
            do {
                try await keep(current)
            } catch {
                SonicLog.spotify.error("the renewed sign-in could not be kept, and will be asked for again")
            }
        }
        use(grant)
        return grant.accessToken
    }

    private func use(_ grant: SpotifyGrant) {
        access = (grant.accessToken, clock.now + grant.lifetime)
    }

    private func stored() async throws -> Credentials? {
        if let credentials { return credentials }
        do {
            credentials = try await secrets.read().flatMap { try? JSONDecoder().decode(Credentials.self, from: $0) }
        } catch let error as KeychainError {
            throw SpotifyError(.failed, error.message)
        }
        return credentials
    }

    private func keep(_ new: Credentials) async throws {
        do {
            try await secrets.write(try JSONEncoder().encode(new))
        } catch let error as KeychainError {
            throw SpotifyError(.failed, error.message)
        }
    }
}

extension KeychainSecretStore {
    /// The sign-in that saves episodes to Spotify.
    static let spotifySaves = KeychainSecretStore(
        service: "io.github.digster.sonic.spotify", account: "Spotify sign-in", label: "Sonic: Spotify sign-in")
}
