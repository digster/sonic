import Foundation
import SonicModel
import SonicSignIn
import SonicSync

/// The client id of the owner's own Spotify app. No secret goes with it: PKCE
/// needs none.
public enum SpotifyClientID {
    /// `text` as a client id, or nil when it is not one: 32 ASCII letters and digits.
    public static func cleaned(_ text: String) -> String? {
        let id = text.trimmingWhitespace
        let isID =
            id.utf8.count == 32
            && id.utf8.allSatisfy { (0x30...0x39).contains($0) || (0x61...0x7A).contains($0.asciiLowercased) }
        return isID ? id : nil
    }
}

/// What a sign-in lets Sonic do. It asks for one thing at a time, when that is wanted.
enum SpotifyScope: String {
    /// Reading the library: followed shows and saved episodes. The import's.
    case read = "user-library-read"
    /// Saving to it. This neither reads what is there nor touches playlists.
    case save = "user-library-modify"
}

/// What Spotify gives for a sign-in, or for renewing one.
struct SpotifyGrant: Sendable {
    let accessToken: String
    /// How long `accessToken` is good for.
    let lifetime: Duration
    /// Renews the sign-in, once: the answer has the next one. Nil in a renewal that leaves
    /// the one there is as it was.
    let refreshToken: String?
}

/// Signs in to Spotify in the owner's browser (PKCE and a loopback redirect).
///
/// The import's token is good for an hour and is kept nowhere: the next import signs in
/// again, which Spotify answers without asking once it has been agreed to. Saving
/// episodes goes on for months, so `SpotifyAccess` keeps what renews that sign-in.
public struct SpotifySignIn: Sendable {
    /// The redirect address to register in the Spotify app's settings. Spotify
    /// wants a port there, but takes any port at sign-in, so Sonic waits on a free
    /// one and `sonic-tools spotify-import`, which uses 8888, shares the registration.
    public static let registeredRedirectURI = "http://127.0.0.1:8888/callback"
    /// How long the owner has at Spotify's pages.
    private static let timeout: Duration = .seconds(600)
    private static let service = SignInService(
        name: "Spotify", declined: "Sonic was not given access to your Spotify library.", path: "/callback",
        log: SonicLog.spotify)

    private let http: SpotifyHTTP
    private let authorizationURL: URL
    private let tokenURL: URL
    private let openBrowser: @Sendable (URL) async -> Bool

    /// `openBrowser` shows a page in the owner's browser and says whether it could.
    public init(openBrowser: @escaping @Sendable (URL) async -> Bool) {
        self.init(
            configuration: SpotifyHTTP.defaultConfiguration(),
            authorizationURL: URL(string: "https://accounts.spotify.com/authorize")!,
            tokenURL: URL(string: "https://accounts.spotify.com/api/token")!, openBrowser: openBrowser)
    }

    init(
        configuration: URLSessionConfiguration, authorizationURL: URL, tokenURL: URL,
        openBrowser: @escaping @Sendable (URL) async -> Bool
    ) {
        http = SpotifyHTTP(configuration: configuration)
        self.authorizationURL = authorizationURL
        self.tokenURL = tokenURL
        self.openBrowser = openBrowser
    }

    /// Asks the owner in their browser; returns an access token that reads their library
    /// once they agree. Throws `SpotifyError`, or `CancellationError` when the task is cancelled.
    public func token(clientID: String) async throws -> String {
        try await signIn(clientID: clientID, for: .read).accessToken
    }

    /// Asks the owner in their browser for `scope`; returns once they agree. Throws as `token` does.
    func signIn(clientID: String, for scope: SpotifyScope) async throws -> SpotifyGrant {
        do {
            return try await ask(clientID: clientID, for: scope)
        } catch let error as SignInError {
            throw SpotifyError(.signIn, error.message)
        }
    }

    /// Renews a sign-in without the owner. Throws `SpotifyError`; its kind is `signIn` when
    /// this refresh token will never work again.
    func renew(clientID: String, refreshToken: String) async throws -> SpotifyGrant {
        let (_, grant) = try await requestGrant(
            [("grant_type", "refresh_token"), ("refresh_token", refreshToken), ("client_id", clientID)],
            refused: "The Spotify sign-in has ended. Sign in again.")
        return grant
    }

    private func ask(clientID: String, for scope: SpotifyScope) async throws -> SpotifyGrant {
        let proof = ProofKey()
        let state = ProofKey.randomToken()
        let receiver = try await LoopbackReceiver.start(Self.service, state: state)
        defer { receiver.stop() }

        var page = URLComponents(url: authorizationURL, resolvingAgainstBaseURL: false)!
        page.percentEncodedQuery = FormEncoding.encode([
            ("client_id", clientID), ("response_type", "code"), ("redirect_uri", receiver.redirectURI),
            ("scope", scope.rawValue), ("code_challenge_method", "S256"), ("code_challenge", proof.challenge),
            ("state", state),
        ])
        guard await openBrowser(page.url!) else { throw SignInError("Your browser could not be opened.") }
        let code = try await receiver.code(timeout: Self.timeout)

        let (granted, grant) = try await requestGrant(
            [
                ("grant_type", "authorization_code"), ("code", code), ("redirect_uri", receiver.redirectURI),
                ("client_id", clientID), ("code_verifier", proof.verifier),
            ], refused: "Spotify did not accept the sign-in. Try again.")
        // The owner cannot untick a scope at Spotify, but the answer says what was
        // granted; a missing one means "as asked" (RFC 6749, 5.1).
        if let granted, !granted.split(separator: " ").contains(scope.rawValue[...]) {
            throw SignInError("Spotify did not let Sonic use your library. Try again.")
        }
        SonicLog.spotify.info("signed in to Spotify (\(scope.rawValue, privacy: .public))")
        return grant
    }

    // MARK: - Spotify's token endpoint

    /// Asks for tokens; returns them and the scopes granted, when the answer names them.
    /// `refused` is what to say when Spotify does not take the code or the refresh token.
    private func requestGrant(
        _ fields: [(String, String)], refused: String
    ) async throws -> (scopes: String?, grant: SpotifyGrant) {
        var request = URLRequest(url: tokenURL)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data(FormEncoding.encode(fields).utf8)
        let answer = try await http.send(request)
        let body = (try? StrictJSONParser.parse(answer.body))?.objectValue
        guard answer.status == 200 else {
            let error = body?.string("error")
            SonicLog.spotify.warning(
                "Spotify's token endpoint answered \(answer.status) (\(error ?? "no reason", privacy: .public))")
            if answer.status == 429 || answer.status >= 500 {
                throw SpotifyError(
                    .busy, "Spotify is busy. Try again in a few minutes.", retryAfterSeconds: answer.retryAfterSeconds)
            }
            throw SpotifyError(
                .signIn,
                error == "invalid_client"
                    ? "Spotify does not know this client ID. Check it in your Spotify app’s settings." : refused)
        }
        guard let token = body?.string("access_token"), !token.isEmpty else {
            throw SpotifyError(.unreadable, "Spotify’s sign-in answer could not be read.")
        }
        let seconds = body?["expires_in"]?.numberValue?.double ?? 0
        return (
            body?.string("scope"),
            SpotifyGrant(
                accessToken: token, lifetime: .seconds(min(max(0, seconds), 86_400)),
                refreshToken: body?.string("refresh_token"))
        )
    }
}
