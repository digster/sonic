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

/// Signs in to Spotify in the owner's browser (PKCE and a loopback redirect), to
/// read their library once.
///
/// The token is good for an hour and is kept nowhere: the next import signs in
/// again, which Spotify answers without asking once it has been agreed to.
public struct SpotifySignIn: Sendable {
    /// The redirect address to register in the Spotify app's settings. Spotify
    /// wants a port there, but takes any port at sign-in, so Sonic waits on a free
    /// one and `sonic-tools spotify-import`, which uses 8888, shares the registration.
    public static let registeredRedirectURI = "http://127.0.0.1:8888/callback"
    /// Reading the library: followed shows and saved episodes. Nothing else.
    static let scope = "user-library-read"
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

    /// Asks the owner in their browser; returns an access token once they agree.
    /// Throws `SpotifyError`, or `CancellationError` when the task is cancelled.
    public func token(clientID: String) async throws -> String {
        do {
            return try await askForToken(clientID: clientID)
        } catch let error as SignInError {
            throw SpotifyError(.signIn, error.message)
        }
    }

    private func askForToken(clientID: String) async throws -> String {
        let proof = ProofKey()
        let state = ProofKey.randomToken()
        let receiver = try await LoopbackReceiver.start(Self.service, state: state)
        defer { receiver.stop() }

        var page = URLComponents(url: authorizationURL, resolvingAgainstBaseURL: false)!
        page.percentEncodedQuery = FormEncoding.encode([
            ("client_id", clientID), ("response_type", "code"), ("redirect_uri", receiver.redirectURI),
            ("scope", Self.scope), ("code_challenge_method", "S256"), ("code_challenge", proof.challenge),
            ("state", state),
        ])
        guard await openBrowser(page.url!) else { throw SignInError("Your browser could not be opened.") }
        let code = try await receiver.code(timeout: Self.timeout)

        var request = URLRequest(url: tokenURL)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data(
            FormEncoding.encode([
                ("grant_type", "authorization_code"), ("code", code), ("redirect_uri", receiver.redirectURI),
                ("client_id", clientID), ("code_verifier", proof.verifier),
            ]).utf8)
        let answer = try await http.send(request)
        let body = (try? StrictJSONParser.parse(answer.body))?.objectValue
        guard answer.status == 200 else {
            let error = body?.string("error")
            SonicLog.spotify.warning(
                "Spotify's token endpoint answered \(answer.status) (\(error ?? "no reason", privacy: .public))")
            if answer.status == 429 || answer.status >= 500 {
                throw SpotifyError(.busy, "Spotify is busy. Try again in a few minutes.")
            }
            throw SignInError(
                error == "invalid_client"
                    ? "Spotify does not know this client ID. Check it in your Spotify app’s settings."
                    : "Spotify did not accept the sign-in. Try again.")
        }
        guard let token = body?.string("access_token"), !token.isEmpty else {
            throw SpotifyError(.unreadable, "Spotify’s sign-in answer could not be read.")
        }
        // The owner cannot untick a scope at Spotify, but the answer says what was
        // granted; a missing one means "as asked" (RFC 6749, 5.1).
        if let granted = body?.string("scope"), !granted.split(separator: " ").contains(Self.scope[...]) {
            throw SignInError("Spotify did not let Sonic read your library. Try again.")
        }
        SonicLog.spotify.info("signed in to Spotify")
        return token
    }
}
