import CryptoKit
import Foundation
import SonicDriveTestSupport
import SonicSync
import Synchronization
import Testing

@testable import SonicDrive

/// Google's sign-in as far as Sonic uses it: the consent page (what the owner
/// does there is the test's choice) and the token endpoint, which checks the
/// PKCE proof and the redirect address as Google does.
private final class FakeGoogle: Sendable {
    /// What the owner does on Google's page.
    enum Owner: Sendable {
        case agrees
        case declines
        /// Another program calls the port first, then the owner agrees.
        case agreesAfterStranger
        case neverAnswers
    }

    private struct State {
        var page: [String: String] = [:]
        var requests: [SeenRequest] = []
        var refreshAnswer: FakeAnswer?
        var scope: String? = GoogleAccess.scope
        var expiresIn = 3600
        var issued = 0
        var browserPages: [String] = []
    }

    static let client = OAuthClient(id: "123-abc.apps.googleusercontent.com", secret: "a+b/c=d")
    private let state = Mutex(State())
    private let owner: Owner
    let secrets = MemorySecretStore()

    init(_ owner: Owner = .agrees) {
        self.owner = owner
    }

    var requests: [SeenRequest] { state.withLock { $0.requests } }
    var browserPages: [String] { state.withLock { $0.browserPages } }
    var page: [String: String] { state.withLock { $0.page } }
    func grant(scope: String?) { state.withLock { $0.scope = scope } }
    func answerRefresh(_ answer: FakeAnswer?) { state.withLock { $0.refreshAnswer = answer } }
    func setExpiry(_ seconds: Int) { state.withLock { $0.expiresIn = seconds } }

    /// A fresh `GoogleAccess`, as after a restart, over the same Keychain.
    func access() -> GoogleAccess {
        GoogleAccess(
            secrets: secrets, configuration: HandlerURLProtocol.configuration(),
            tokenURL: HandlerURLProtocol.serve { [self] in tokens($0) }.appending(path: "token")
        ) { [self] in
            await visit($0)
            return true
        }
    }

    /// The owner's browser at Google's page.
    private func visit(_ page: URL) async {
        let items = URLComponents(url: page, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let query = Dictionary(uniqueKeysWithValues: items.map { ($0.name, $0.value ?? "") })
        state.withLock { $0.page = query }
        let back = query["redirect_uri"]!
        func go(_ path: String) async {
            guard let (data, _) = try? await URLSession.shared.data(from: URL(string: back + path)!) else { return }
            state.withLock { $0.browserPages.append(String(decoding: data, as: UTF8.self)) }
        }
        let answer = "/?state=\(query["state"]!)&code=4%2F0Ab_c&scope=x"
        // The browser comes back on its own; opening the page does not wait for it.
        Task { [owner] in
            switch owner {
            case .agrees: await go(answer)
            case .declines: await go("/?state=\(query["state"]!)&error=access_denied")
            case .agreesAfterStranger:
                await go("/favicon.ico")
                await go("/?state=guess&code=evil")
                await go("/?state=guess&error=access_denied")
                await go(answer)
            case .neverAnswers: break
            }
        }
    }

    private func tokens(_ request: SeenRequest) -> FakeAnswer {
        state.withLock { state in
            state.requests.append(request)
            guard request.form("client_id") == Self.client.id, request.form("client_secret") == Self.client.secret
            else { return Self.refusal(401, "invalid_client") }
            // The number the next token would have; only an answer that gives one counts.
            let number = state.issued + 1
            var answer = JSONObject([
                ("access_token", .string("access-\(number)")), ("token_type", .string("Bearer")),
                ("expires_in", .number(.of(state.expiresIn))),
            ])
            answer["scope"] = state.scope.map(JSONValue.string)
            switch request.form("grant_type") {
            case "authorization_code":
                let proof = Data(SHA256.hash(data: Data((request.form("code_verifier") ?? "").utf8)))
                    .base64EncodedString().replacing("+", with: "-").replacing("/", with: "_")
                    .replacing("=", with: "")
                guard request.form("code") == "4/0Ab_c", proof == state.page["code_challenge"],
                    request.form("redirect_uri") == state.page["redirect_uri"]
                else { return Self.refusal(400, "invalid_grant") }
                answer["refresh_token"] = .string("refresh-1")
                state.issued = number
                return .json(answer)
            case "refresh_token":
                if let refused = state.refreshAnswer { return refused }
                guard request.form("refresh_token") == "refresh-1" else { return Self.refusal(400, "invalid_grant") }
                state.issued = number
                return .json(answer)
            default:
                return Self.refusal(400, "unsupported_grant_type")
            }
        }
    }

    static func refusal(_ status: Int, _ error: String) -> FakeAnswer {
        .json(JSONObject([("error", .string(error)), ("error_description", .string("because"))]), status: status)
    }
}

@Suite("Signing in to Google")
struct GoogleAccessTests {
    private func signedIn(_ google: FakeGoogle) async throws -> GoogleAccess {
        let access = google.access()
        try await access.setClient(FakeGoogle.client)
        try await access.signIn()
        return access
    }

    @Test("the owner agrees in the browser: PKCE holds, and the sign-in outlives a restart")
    func signIn() async throws {
        let google = FakeGoogle()
        let access = google.access()
        #expect(try await !access.hasClient())
        await #expect(throws: SignInError.self) { try await access.signIn() }

        try await access.setClient(FakeGoogle.client)
        try await access.signIn()

        #expect(try await access.token() == "access-1")
        #expect(google.page["scope"] == "https://www.googleapis.com/auth/drive.file")
        #expect(google.page["code_challenge_method"] == "S256")
        #expect(google.page["redirect_uri"]?.hasPrefix("http://127.0.0.1:") == true)
        #expect(google.browserPages.first?.contains("Back to Sonic") == true)

        // Another launch: the Keychain has what it needs, but never an access token.
        let stored = String(decoding: try #require(google.secrets.stored), as: UTF8.self)
        #expect(stored.contains("refresh-1"))
        #expect(!stored.contains("access-1"))
        #expect(try await google.access().token() == "access-2")
    }

    @Test("only the answer with this sign-in's state counts")
    func strangers() async throws {
        let google = FakeGoogle(.agreesAfterStranger)
        let access = try await signedIn(google)
        #expect(try await access.token() == "access-1")
        #expect(google.browserPages.count { $0.contains("Nothing here") } == 3)
    }

    @Test("saying no at Google, or leaving Drive unticked, says so and stores no sign-in")
    func declined() async throws {
        await #expect(throws: SignInError.declined) { _ = try await signedIn(FakeGoogle(.declines)) }

        let google = FakeGoogle()
        google.grant(scope: "openid")
        let error = await #expect(throws: SignInError.self) { _ = try await signedIn(google) }
        #expect(error?.message.contains("not ticked") == true)
        await #expect(throws: DriveError.signInRequired()) { try await google.access().token() }
    }

    @Test("a sign-in the owner gives up on stops waiting at once")
    func cancelled() async throws {
        let google = FakeGoogle(.neverAnswers)
        let access = google.access()
        try await access.setClient(FakeGoogle.client)
        let task = Task { try await access.signIn() }
        while google.page.isEmpty { try await Task.sleep(for: .milliseconds(5)) }
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
    }

    @Test("a token is used until it is about to expire, and one renewal serves everyone waiting")
    func renewal() async throws {
        let google = FakeGoogle()
        google.setExpiry(30)  // inside the margin: never used twice
        let access = try await signedIn(google)
        google.setExpiry(3600)
        #expect(google.requests.count == 1)

        let tokens = try await withThrowingTaskGroup(of: String.self) { group in
            for _ in 0..<8 { group.addTask { try await access.token() } }
            return try await group.reduce(into: Set<String>()) { $0.insert($1) }
        }
        #expect(tokens == ["access-2"])
        #expect(google.requests.count == 2)

        // Drive refused it: the next one is fresh. Another's refusal changes nothing.
        await access.invalidate("access-1")
        #expect(try await access.token() == "access-2")
        await access.invalidate("access-2")
        #expect(try await access.token() == "access-3")
    }

    @Test("a lapsed sign-in asks for a new one and is forgotten; the client stays")
    func lapsed() async throws {
        let google = FakeGoogle()
        _ = try await signedIn(google)
        google.answerRefresh(FakeGoogle.refusal(400, "invalid_grant"))
        let access = google.access()
        await #expect(throws: DriveError.signInRequired()) { try await access.token() }

        google.answerRefresh(nil)
        await #expect(throws: DriveError.signInRequired()) { try await access.token() }
        #expect(try await google.access().hasClient())
        #expect(google.requests.count == 2)  // the sign-in and the one refusal
    }

    @Test("Google being down keeps the sign-in; a client Google refuses is named")
    func refusals() async throws {
        let google = FakeGoogle()
        _ = try await signedIn(google)
        let access = google.access()
        google.answerRefresh(FakeAnswer(status: 503))
        await #expect(throws: DriveError.unavailable("Google answered 503")) { try await access.token() }
        google.answerRefresh(FakeGoogle.refusal(401, "deleted_client"))
        await #expect(throws: DriveError.refused(status: 401, reason: "deleted_client", message: "because")) {
            try await access.token()
        }
        google.answerRefresh(nil)
        #expect(try await access.token() == "access-2")
    }

    @Test("signing out forgets this Mac's sign-in and tells Google nothing, so the phone stays signed in")
    func signOut() async throws {
        let google = FakeGoogle()
        let access = try await signedIn(google)
        let before = google.requests.count
        await access.signOut()
        #expect(google.requests.count == before)
        await #expect(throws: DriveError.signInRequired()) { try await access.token() }
        #expect(try await access.hasClient())
        #expect(!String(decoding: try #require(google.secrets.stored), as: UTF8.self).contains("refresh-1"))
    }

    @Test("another client starts over; the same one again changes nothing")
    func changeClient() async throws {
        let google = FakeGoogle()
        let access = try await signedIn(google)
        try await access.setClient(FakeGoogle.client)
        #expect(try await access.token() == "access-1")
        try await access.setClient(OAuthClient(id: "9-z.apps.googleusercontent.com", secret: "s"))
        await #expect(throws: DriveError.signInRequired()) { try await access.token() }
    }

    @Test("a refused Keychain is its own error, not a lapsed sign-in")
    func keychain() async throws {
        let google = FakeGoogle()
        _ = try await signedIn(google)
        google.secrets.fail(with: .keychain("no"))
        let access = google.access()
        await #expect(throws: DriveError.keychain("no")) { try await access.token() }
        google.secrets.fail(with: nil)
        #expect(try await access.token() == "access-2")
    }

    @Test("a client file gives its id and secret, and nothing else")
    func clientFile() throws {
        func read(_ text: String) throws -> OAuthClient { try OAuthClient(file: Array(text.utf8)) }
        let id = "1-a.apps.googleusercontent.com"
        let client = try read(
            #"{"installed":{"client_id":"\#(id)","project_id":"sonic","token_uri":"https://evil.example.com","client_secret":"s","redirect_uris":["http://localhost"]}}"#
        )
        #expect(client == OAuthClient(id: id, secret: "s"))

        for (text, hint) in [
            (#"{"web":{"client_id":"\#(id)","client_secret":"s"}}"#, "Desktop app"),
            (#"{"installed":{"client_id":"\#(id)"}}"#, "Download it again"),
            (#"{"installed":{"client_id":"evil","client_secret":"s"}}"#, "Download it again"),
            (#"{"type":"service_account"}"#, "not a Google client file"),
            ("<opml/>", "not a Google client file"),
        ] {
            let error = #expect(throws: OAuthClient.FileError.self) { try read(text) }
            #expect(error?.message.contains(hint) == true, "\(text)")
        }
    }

    @Test(
        "requests to the loopback port are read strictly",
        arguments: [
            ("GET /?state=s&code=4%2Fx HTTP/1.1", LoopbackReceiver.Verdict.code("4/x")),
            ("GET /?code=c&state=s HTTP/1.1", .code("c")),
            ("GET /?state=s&error=access_denied HTTP/1.1", .refused("access_denied")),
            ("GET /?state=s HTTP/1.1", .refused("no code")),
            ("GET /?state=S&code=c HTTP/1.1", .notOurs), ("GET /?code=c HTTP/1.1", .notOurs),
            ("GET /other?state=s&code=c HTTP/1.1", .notOurs), ("POST /?state=s&code=c HTTP/1.1", .notOurs),
            ("GET /?state=s&code=c", .notOurs), ("", .notOurs),
        ])
    func verdicts(line: String, expected: LoopbackReceiver.Verdict) {
        #expect(LoopbackReceiver.verdict(on: line + "\r\nHost: 127.0.0.1\r\n\r\n", state: "s") == expected)
    }

    @Test("form fields are escaped, so a + in a secret stays one")
    func forms() {
        #expect(GoogleAccess.formEncoded([("a", "x+y/z=&é"), ("b", "-._~")]) == "a=x%2By%2Fz%3D%26%C3%A9&b=-._~")
    }
}
