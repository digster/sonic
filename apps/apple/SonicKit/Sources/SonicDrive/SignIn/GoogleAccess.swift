import CryptoKit
import Foundation
import SonicModel
import SonicSync

/// Google's permission for Sonic to use the files it creates in the owner's
/// Drive, and the access tokens that carry it. Behind a protocol so sync can be
/// tested without Google.
public protocol DriveAccess: AccessTokens {
    /// Whether the owner has given Sonic their Google client.
    func hasClient() async throws -> Bool
    /// Keeps a new client. An earlier sign-in, made with another client, is forgotten.
    func setClient(_ client: OAuthClient) async throws
    /// Asks the owner in their browser; returns once they have agreed.
    func signIn() async throws
    /// Forgets this Mac's sign-in, keeping the client for the next one.
    func signOut() async
}

/// `DriveAccess` with Google's sign-in for desktop apps (plan, "Signing in to
/// Google"): the system browser, PKCE, and a loopback redirect. It asks for
/// drive.file only: the files Sonic creates, nothing else in the Drive.
///
/// The client and the refresh token are one Keychain item, read when first
/// needed. Access tokens last about an hour and stay in memory.
///
/// Signing out never revokes the access at Google: revoking one client's token
/// ends every client's in the project, so it would sign the phone out as well.
public actor GoogleAccess: DriveAccess {
    static let scope = "https://www.googleapis.com/auth/drive.file"
    /// How long the owner has at Google's pages.
    private static let signInTimeout: Duration = .seconds(600)
    /// A token this close to its end is replaced before it is used.
    private static let expiryMargin: Duration = .seconds(60)

    private struct Credentials: Codable {
        var client: OAuthClient
        var refreshToken: String?
    }

    private struct AccessToken {
        let value: String
        let expiresAt: ContinuousClock.Instant
    }

    private let secrets: any SecretStore
    private let openBrowser: @Sendable (URL) async -> Bool
    private let http: GoogleHTTP
    private let authorizationURL: URL
    private let tokenURL: URL
    private let clock = ContinuousClock()

    /// Nil until read from `secrets`.
    private var credentials: Credentials?
    private var access: AccessToken?
    /// The renewal under way, shared by every request that needs a token meanwhile.
    private var renewal: Task<String, any Error>?

    /// `openBrowser` shows a page in the owner's browser and says whether it
    /// could. The rest is for tests; the defaults are Google's.
    public init(
        secrets: any SecretStore = KeychainSecretStore(), configuration: URLSessionConfiguration? = nil,
        authorizationURL: URL = URL(string: "https://accounts.google.com/o/oauth2/v2/auth")!,
        tokenURL: URL = URL(string: "https://oauth2.googleapis.com/token")!,
        openBrowser: @escaping @Sendable (URL) async -> Bool
    ) {
        self.secrets = secrets
        self.openBrowser = openBrowser
        http = GoogleHTTP(configuration: configuration ?? GoogleHTTP.defaultConfiguration())
        self.authorizationURL = authorizationURL
        self.tokenURL = tokenURL
    }

    // MARK: - The client

    public func hasClient() async throws -> Bool {
        try await stored() != nil
    }

    public func setClient(_ client: OAuthClient) async throws {
        if let current = try? await stored(), current.client == client { return }
        try await store(Credentials(client: client))
        access = nil
    }

    // MARK: - Tokens

    public func token() async throws -> String {
        if let access, clock.now + Self.expiryMargin < access.expiresAt { return access.value }
        if let renewal { return try await renewal.value }
        let task = Task { try await renew() }
        renewal = task
        defer { renewal = nil }
        return try await task.value
    }

    public func invalidate(_ token: String) {
        if access?.value == token { access = nil }
    }

    /// A new access token for the stored sign-in.
    private func renew() async throws -> String {
        guard let credentials = try await stored(), let refreshToken = credentials.refreshToken else {
            throw DriveError.signInRequired()
        }
        do {
            let answer = try await requestTokens(
                credentials.client,
                [
                    ("grant_type", "refresh_token"), ("refresh_token", refreshToken),
                ])
            return try keep(answer).value
        } catch DriveError.signInRequired(let message) {
            // Lapsed (weekly while the project is in Testing) or withdrawn: this one never works again.
            SonicLog.drive.warning("the Google sign-in has lapsed")
            try? await store(Credentials(client: credentials.client))
            throw DriveError.signInRequired(message)
        }
    }

    // MARK: - Signing in and out

    public func signIn() async throws {
        guard let client = try await stored()?.client else {
            throw SignInError("Choose your Google client file first.")
        }
        let verifier = Self.randomToken()
        let state = Self.randomToken()
        let receiver = try await LoopbackReceiver.start(state: state)
        defer { receiver.stop() }

        let page = signInPage(client, redirectURI: receiver.redirectURI, verifier: verifier, state: state)
        guard await openBrowser(page) else { throw SignInError("Your browser could not be opened.") }
        let code = try await receiver.code(timeout: Self.signInTimeout)

        let answer: JSONObject
        do {
            answer = try await requestTokens(
                client,
                [
                    ("grant_type", "authorization_code"), ("code", code), ("code_verifier", verifier),
                    ("redirect_uri", receiver.redirectURI),
                ])
        } catch DriveError.signInRequired {
            throw SignInError("Google did not accept the sign-in. Try again.")
        }
        // Google's page lets the owner leave the box for the files unticked. A
        // missing scope means "as asked" (RFC 6749, 5.1).
        if let granted = answer.string("scope"), !granted.split(separator: " ").contains(Self.scope[...]) {
            throw SignInError("Google Drive was not ticked on Google’s page, so Sonic cannot sync. Try again.")
        }
        guard let refreshToken = answer.string("refresh_token") else {
            throw SignInError("Google sent no lasting sign-in. Try again.")
        }
        try await store(Credentials(client: client, refreshToken: refreshToken))
        _ = try keep(answer)
        SonicLog.drive.info("signed in to Google")
    }

    public func signOut() async {
        access = nil
        guard let client = try? await stored()?.client else { return }
        try? await store(Credentials(client: client))
        SonicLog.drive.info("forgot the Google sign-in")
    }

    /// Google's consent page for this sign-in.
    private func signInPage(_ client: OAuthClient, redirectURI: String, verifier: String, state: String) -> URL {
        let challenge = Data(SHA256.hash(data: Data(verifier.utf8))).base64URL
        var components = URLComponents(url: authorizationURL, resolvingAgainstBaseURL: false)!
        components.percentEncodedQuery = Self.formEncoded([
            ("client_id", client.id), ("redirect_uri", redirectURI), ("response_type", "code"),
            ("scope", Self.scope), ("code_challenge", challenge), ("code_challenge_method", "S256"),
            ("state", state),
        ])
        return components.url!
    }

    // MARK: - Google's token endpoint

    /// Asks for tokens and returns the answer. A refused grant is
    /// `signInRequired`; any other refusal carries Google's own error code.
    private func requestTokens(_ client: OAuthClient, _ fields: [(String, String)]) async throws -> JSONObject {
        var request = URLRequest(url: tokenURL)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data(
            Self.formEncoded([("client_id", client.id), ("client_secret", client.secret)] + fields).utf8)
        let answer = try await http.send(request, maxBytes: 1 << 20)
        let body = (try? StrictJSONParser.parse(answer.body))?.objectValue
        if (200..<300).contains(answer.status) {
            guard let body else { throw DriveError.malformed("Google’s sign-in answer cannot be read") }
            return body
        }
        let error = body?.string("error")
        SonicLog.drive.warning(
            "Google's token endpoint answered \(answer.status) (\(error ?? "no reason", privacy: .public))")
        switch (answer.status, error) {
        case (429, _): throw DriveError.rateLimited(retryAfterSeconds: answer.retryAfterSeconds)
        case (500..., _): throw DriveError.unavailable("Google answered \(answer.status)")
        case (_, "invalid_grant"): throw DriveError.signInRequired()
        default:
            throw DriveError.refused(
                status: answer.status, reason: error,
                message: body?.string("error_description") ?? error ?? "Google answered \(answer.status)")
        }
    }

    private func keep(_ answer: JSONObject) throws -> AccessToken {
        guard let value = answer.string("access_token") else {
            throw DriveError.malformed("Google’s sign-in answer has no token")
        }
        let seconds = answer["expires_in"]?.numberValue?.double ?? 0
        let token = AccessToken(value: value, expiresAt: clock.now + .seconds(min(max(0, seconds), 86_400)))
        access = token
        return token
    }

    // MARK: - Storage and helpers

    private func stored() async throws -> Credentials? {
        if let credentials { return credentials }
        guard let data = try await secrets.read() else { return nil }
        credentials = try? JSONDecoder().decode(Credentials.self, from: data)
        return credentials
    }

    private func store(_ new: Credentials) async throws {
        credentials = new
        try await secrets.write(try JSONEncoder().encode(new))
    }

    /// 256 random bits, as 43 URL-safe characters: a PKCE verifier's shortest form.
    private static func randomToken() -> String {
        var generator = SystemRandomNumberGenerator()
        return Data((0..<32).map { _ in UInt8.random(in: .min ... .max, using: &generator) }).base64URL
    }

    /// `application/x-www-form-urlencoded`, everything but unreserved characters escaped.
    static func formEncoded(_ fields: [(String, String)]) -> String {
        var allowed = CharacterSet(charactersIn: "-._~")
        allowed.insert(charactersIn: "a"..."z")
        allowed.insert(charactersIn: "A"..."Z")
        allowed.insert(charactersIn: "0"..."9")
        return fields.map { name, value in
            "\(name)=\(value.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")"
        }.joined(separator: "&")
    }
}

extension Data {
    /// Base64 with the URL alphabet and no padding (RFC 7636).
    fileprivate var base64URL: String {
        base64EncodedString().replacing("+", with: "-").replacing("/", with: "_").replacing("=", with: "")
    }
}
