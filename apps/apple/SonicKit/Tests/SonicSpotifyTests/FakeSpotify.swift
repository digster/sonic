import CryptoKit
import Foundation
import SonicSync
import SonicWebTestSupport
import Synchronization

@testable import SonicSpotify

/// Spotify as far as the import uses it: the page that asks the owner (what they
/// do there is the test's choice), the token endpoint, which checks the PKCE
/// proof and the redirect address, and the two lists of the library, in pages.
final class FakeSpotify: Sendable {
    /// What the owner does on Spotify's page.
    enum Owner: Sendable {
        case agrees
        case declines
        case neverAnswers
    }

    private struct State {
        var page: [String: String] = [:]
        var requests: [SeenRequest] = []
        var queued: [FakeAnswer] = []
        var lists: [String: [JSONValue]] = [:]
        var waits: [Duration] = []
        var scope = "user-library-read"
    }

    static let clientID = "0123456789abcdef0123456789ABCDEF"
    static let token = "spotify-token"
    private let owner: Owner
    private let pageSize: Int
    private let state = Mutex(State())

    init(_ owner: Owner = .agrees, pageSize: Int = 2) {
        self.owner = owner
        self.pageSize = pageSize
    }

    var requests: [SeenRequest] { state.withLock { $0.requests } }
    /// What the browser was asked to open, as the page's query.
    var page: [String: String] { state.withLock { $0.page } }
    /// The waits the client sat through.
    var waits: [Duration] { state.withLock { $0.waits } }

    /// Answers the next request with `answer`, whatever it asks.
    func queue(_ answer: FakeAnswer) { state.withLock { $0.queued.append(answer) } }
    func grant(scope: String) { state.withLock { $0.scope = scope } }

    func setShows(_ shows: [JSONObject]) {
        state.withLock { $0.lists["shows"] = shows.map { .object(JSONObject([("show", .object($0))])) } }
    }

    func setEpisodes(_ episodes: [JSONObject]) {
        state.withLock { $0.lists["episodes"] = episodes.map { .object(JSONObject([("episode", .object($0))])) } }
    }

    func client(token: String = FakeSpotify.token) -> SpotifyClient {
        SpotifyClient(token: token, configuration: HandlerURLProtocol.configuration { [self] in answer($0) }) {
            [self] wait in state.withLock { $0.waits.append(wait) }
        }
    }

    func signIn() -> SpotifySignIn {
        SpotifySignIn(
            configuration: HandlerURLProtocol.configuration { [self] in tokens($0) },
            authorizationURL: URL(string: "https://accounts.spotify.com/authorize")!,
            tokenURL: URL(string: "https://accounts.spotify.com/api/token")!
        ) { [self] page in
            visit(page)
            return true
        }
    }

    // MARK: - Spotify's answers

    /// The owner's browser at Spotify's page.
    private func visit(_ page: URL) {
        let items = URLComponents(url: page, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let query = Dictionary(uniqueKeysWithValues: items.map { ($0.name, $0.value ?? "") })
        state.withLock { $0.page = query }
        let answer: String
        switch owner {
        case .agrees: answer = "code=AQ%2Fcode"
        case .declines: answer = "error=access_denied"
        case .neverAnswers: return
        }
        let back = URL(string: "\(query["redirect_uri"]!)?\(answer)&state=\(query["state"]!)")!
        Task { _ = try? await URLSession.shared.data(from: back) }
    }

    private func tokens(_ request: SeenRequest) -> FakeAnswer {
        state.withLock { state in
            state.requests.append(request)
            if !state.queued.isEmpty { return state.queued.removeFirst() }
            let proof = Data(SHA256.hash(data: Data((request.form("code_verifier") ?? "").utf8)))
                .base64EncodedString().replacing("+", with: "-").replacing("/", with: "_").replacing("=", with: "")
            guard request.method == "POST", request.form("grant_type") == "authorization_code",
                request.form("client_id") == Self.clientID, request.form("code") == "AQ/code",
                proof == state.page["code_challenge"], request.form("redirect_uri") == state.page["redirect_uri"]
            else { return Self.refusal("invalid_grant") }
            return .json(
                JSONObject([
                    ("access_token", .string(Self.token)), ("token_type", .string("Bearer")),
                    ("scope", .string(state.scope)), ("expires_in", .number(.of(3600))),
                    ("refresh_token", .string("refresh")),
                ]))
        }
    }

    static func refusal(_ error: String) -> FakeAnswer {
        .json(JSONObject([("error", .string(error)), ("error_description", .string("No."))]), status: 400)
    }

    private func answer(_ request: SeenRequest) -> FakeAnswer {
        state.withLock { state in
            state.requests.append(request)
            if !state.queued.isEmpty { return state.queued.removeFirst() }
            guard request.headers["Authorization"] == "Bearer \(Self.token)" else { return FakeAnswer(status: 401) }
            guard request.url.host() == "api.spotify.com", request.path.count == 3, request.path[1] == "me",
                let list = state.lists[request.path[2]]
            else { return FakeAnswer(status: 404) }
            let offset = Int(request.query("offset") ?? "") ?? 0
            let limit = min(pageSize, Int(request.query("limit") ?? "") ?? 20)
            let next =
                offset + limit < list.count
                ? "https://api.spotify.com/v1/me/\(request.path[2])?offset=\(offset + limit)&limit=\(limit)" : nil
            return .json(
                JSONObject([
                    ("items", .array(Array(list.dropFirst(offset).prefix(limit)))), ("next", .string(orNull: next)),
                    ("total", .number(.of(list.count))),
                ]))
        }
    }

    // MARK: - What the library holds

    static func show(_ id: String, _ name: String, publisher: String? = "Example Media") -> JSONObject {
        var show = JSONObject([("id", .string(id)), ("name", .string(name))])
        show["publisher"] = publisher.map(JSONValue.string)
        return show
    }

    static func episode(_ id: String, _ name: String, _ released: String, of show: JSONObject) -> JSONObject {
        JSONObject([
            ("id", .string(id)), ("name", .string(name)), ("release_date", .string(released)),
            ("release_date_precision", .string("day")), ("show", .object(show)),
        ])
    }
}
