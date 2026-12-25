import CryptoKit
import Foundation
import SonicSync
import SonicWebTestSupport
import Synchronization

@testable import SonicSpotify

/// Spotify as far as Sonic uses it: the page that asks the owner (what they do there
/// is the test's choice), the token endpoint, which checks the PKCE proof and the
/// redirect address and takes each refresh token once, the two lists of the library, in
/// pages, and for saving episodes the search, shows' lists, and the library's new door.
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
        /// What a sign-in grants; nil is what was asked.
        var scope: String?
        /// The access tokens that work, and the one refresh token that does.
        var tokens: Set<String> = [FakeSpotify.token]
        var refreshToken: String?
        var renewals = 0
        var tokenLifetime = 3600
        /// The catalogue's episodes, and those that its search does not know yet.
        var catalogue: [JSONObject] = []
        var unsearchable: Set<String> = []
        /// The addresses saved to the library, in order.
        var saved: [String] = []
        var isOffline = false
        /// After so many requests to the API, this answer to every one but those that save.
        var breaking: (after: Int, answer: FakeAnswer)?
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

    /// What was saved to the library, as Spotify's addresses.
    var saved: [String] { state.withLock { $0.saved } }
    /// The requests to the API, without those for tokens.
    var asked: [SeenRequest] { requests.filter { $0.url.host() == "api.spotify.com" } }

    /// Puts episodes (`episode`) in the catalogue, the newest first.
    func publish(_ episodes: [JSONObject], inSearch: Bool = true) {
        state.withLock { state in
            state.catalogue += episodes
            if !inSearch { state.unsearchable.formUnion(episodes.compactMap { $0.string("id") }) }
        }
    }

    /// Answers `count` more requests to the API, then `answer` to all but those that save.
    func breakAfter(_ count: Int, _ answer: FakeAnswer) { state.withLock { $0.breaking = (count, answer) } }

    func setOffline(_ isOffline: Bool) { state.withLock { $0.isOffline = isOffline } }
    /// Ends every access token there is, before its time.
    func endTokens() { state.withLock { $0.tokens = [] } }
    /// How long the tokens given from now on are good for.
    func setTokenLifetime(seconds: Int) { state.withLock { $0.tokenLifetime = seconds } }
    /// Ends the sign-in, as Spotify does after six months.
    func endSignIn() {
        state.withLock {
            $0.tokens = []
            $0.refreshToken = nil
        }
    }

    func setShows(_ shows: [JSONObject]) {
        state.withLock { $0.lists["shows"] = shows.map { .object(JSONObject([("show", .object($0))])) } }
    }

    func setEpisodes(_ episodes: [JSONObject]) {
        state.withLock { $0.lists["episodes"] = episodes.map { .object(JSONObject([("episode", .object($0))])) } }
    }

    func client(token: String = FakeSpotify.token) -> SpotifyClient {
        SpotifyClient(token: token, configuration: HandlerURLProtocol.configuration { [self] in try answer($0) }) {
            [self] wait in state.withLock { $0.waits.append(wait) }
        }
    }

    func client(tokens: any SpotifyTokens) -> SpotifyClient {
        SpotifyClient(tokens: tokens, configuration: HandlerURLProtocol.configuration { [self] in try answer($0) }) {
            [self] wait in state.withLock { $0.waits.append(wait) }
        }
    }

    func signIn() -> SpotifySignIn {
        SpotifySignIn(
            configuration: HandlerURLProtocol.configuration { [self] in try tokens($0) },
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

    private func tokens(_ request: SeenRequest) throws -> FakeAnswer {
        try state.withLock { state in
            if state.isOffline { throw URLError(.notConnectedToInternet) }
            state.requests.append(request)
            if !state.queued.isEmpty { return state.queued.removeFirst() }
            if request.form("grant_type") == "refresh_token" { return Self.renew(request, &state) }
            let proof = Data(SHA256.hash(data: Data((request.form("code_verifier") ?? "").utf8)))
                .base64EncodedString().replacing("+", with: "-").replacing("/", with: "_").replacing("=", with: "")
            guard request.method == "POST", request.form("grant_type") == "authorization_code",
                request.form("client_id") == Self.clientID, request.form("code") == "AQ/code",
                proof == state.page["code_challenge"], request.form("redirect_uri") == state.page["redirect_uri"]
            else { return Self.refusal("invalid_grant") }
            state.tokens = [Self.token]
            state.refreshToken = "refresh"
            return Self.grant(Self.token, scope: state.scope ?? state.page["scope"] ?? "", state)
        }
    }

    /// A refresh token works once: the answer brings the next.
    private static func renew(_ request: SeenRequest, _ state: inout State) -> FakeAnswer {
        guard request.method == "POST", request.form("client_id") == clientID, let current = state.refreshToken,
            request.form("refresh_token") == current
        else { return refusal("invalid_grant") }
        state.renewals += 1
        let token = "\(Self.token)-\(state.renewals)"
        state.tokens.insert(token)
        state.refreshToken = "refresh-\(state.renewals)"
        return grant(token, scope: state.page["scope"] ?? "", state)
    }

    private static func grant(_ token: String, scope: String, _ state: State) -> FakeAnswer {
        .json(
            JSONObject([
                ("access_token", .string(token)), ("token_type", .string("Bearer")), ("scope", .string(scope)),
                ("expires_in", .number(.of(state.tokenLifetime))),
                ("refresh_token", .string(orNull: state.refreshToken)),
            ]))
    }

    static func refusal(_ error: String) -> FakeAnswer {
        .json(JSONObject([("error", .string(error)), ("error_description", .string("No."))]), status: 400)
    }

    private func answer(_ request: SeenRequest) throws -> FakeAnswer {
        try state.withLock { state in
            if state.isOffline { throw URLError(.notConnectedToInternet) }
            state.requests.append(request)
            if !state.queued.isEmpty { return state.queued.removeFirst() }
            let token = request.headers["Authorization"]?.split(separator: " ").last.map(String.init) ?? ""
            guard state.tokens.contains(token) else { return FakeAnswer(status: 401) }
            if request.path.dropFirst() == ["me", "library"] {
                guard request.method == "PUT", let uris = request.query("uris")?.split(separator: ","), uris.count <= 40
                else { return FakeAnswer(status: 400) }
                state.saved += uris.map(String.init)
                return FakeAnswer()
            }
            if let breaking = state.breaking {
                if breaking.after == 0 { return breaking.answer }
                state.breaking?.after -= 1
            }
            if request.path[1] != "me" { return Self.browse(request, state) }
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

    /// The catalogue: its search, which finds what shares a word with the query, a show's
    /// episodes, and one episode.
    private static func browse(_ request: SeenRequest, _ state: State) -> FakeAnswer {
        func listed(_ episode: JSONObject) -> JSONValue {
            var episode = episode
            episode["show"] = nil  // Neither a search nor a show's list says which show it is of.
            return .object(episode)
        }
        func page(_ items: [JSONValue]) -> JSONObject { JSONObject([("items", .array(items)), ("next", .null)]) }
        let limit = Int(request.query("limit") ?? "") ?? 5
        let show = { (episode: JSONObject) in episode["show"]?.objectValue ?? JSONObject() }
        switch (request.path.dropFirst().first, request.path.count) {
        case ("search", 2):
            guard limit <= 10, let query = request.query("q"), query.count <= 250 else {
                return FakeAnswer(status: 400)
            }
            let words = Set(query.lowercased().split(separator: " "))
            func isFound(_ name: String?) -> Bool {
                !words.isDisjoint(with: (name ?? "").lowercased().split(separator: " "))
            }
            if request.query("type") == "show" {
                var shows: [String: JSONObject] = [:]
                for episode in state.catalogue where isFound(show(episode).string("name")) {
                    shows[show(episode).string("id") ?? ""] = show(episode)
                }
                let items = shows.sorted { $0.key < $1.key }.prefix(limit).map { JSONValue.object($0.value) }
                return .json(JSONObject([("shows", .object(page(items)))]))
            }
            let episodes = state.catalogue.filter {
                isFound($0.string("name")) && !state.unsearchable.contains($0.string("id") ?? "")
            }
            // Spotify sends null for what the owner's country does not have.
            return .json(JSONObject([("episodes", .object(page([.null] + episodes.prefix(limit).map(listed))))]))
        case ("shows", 4):
            let episodes = state.catalogue.filter { show($0).string("id") == request.path[2] }
            return .json(page(episodes.prefix(limit).map(listed)))
        case ("episodes", 3):
            guard let episode = state.catalogue.first(where: { $0.string("id") == request.path[2] })
            else { return FakeAnswer(status: 404) }
            return .json(episode)
        default: return FakeAnswer(status: 404)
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
