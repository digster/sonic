import Foundation
import SonicModel
import SonicSync
import Synchronization

/// `DriveAPI` over Drive's REST API, version 3: a port of the phone's
/// `DriveRestClient`. Every request carries a token from `tokens`; a 401 drops
/// that token and tries once more with a fresh one before asking for sign-in.
/// Answers are read with the contract's strict JSON parser, and each one's Date
/// header keeps the estimate of Google's clock current.
public final class DriveRestClient: DriveAPI {
    static let folderType = "application/vnd.google-apps.folder"
    private static let jsonType = "application/json; charset=UTF-8"
    private static let fileFields = "id,name,md5Checksum,createdTime,trashed"
    private static let maxAnswerBytes = 4 << 20
    private static let rateLimitReasons: Set<String> = ["rateLimitExceeded", "userRateLimitExceeded"]

    private let tokens: any AccessTokens
    private let http: GoogleHTTP
    private let baseURL: URL
    private let maxFileBytes: Int
    private let clockOffset = Mutex<Int64?>(nil)

    /// `configuration` and `baseURL` are for tests (a stub `URLProtocol`); the defaults suit the app.
    public init(
        tokens: any AccessTokens, configuration: URLSessionConfiguration? = nil,
        baseURL: URL = URL(string: "https://www.googleapis.com")!, maxFileBytes: Int = 32 << 20
    ) {
        self.tokens = tokens
        http = GoogleHTTP(configuration: configuration ?? GoogleHTTP.defaultConfiguration())
        self.baseURL = baseURL
        self.maxFileBytes = maxFileBytes
    }

    // MARK: - Operations

    public func findFolder(named name: String) async throws -> DriveFile? {
        try await list("name = '\(Self.quote(name))' and mimeType = '\(Self.folderType)' and trashed = false").first
    }

    public func createFolder(named name: String) async throws -> DriveFile {
        let metadata = JSONObject([("name", .string(name)), ("mimeType", .string(Self.folderType))])
        return try Self.file(
            from: try await sendJSON(
                request("POST", ["drive", "v3", "files"], [("fields", Self.fileFields)], json: metadata)))
    }

    public func file(_ id: String) async throws -> DriveFile {
        try Self.file(
            from: try await sendJSON(request("GET", ["drive", "v3", "files", id], [("fields", Self.fileFields)])))
    }

    public func files(in folderID: String) async throws -> [DriveFile] {
        try await list("'\(Self.quote(folderID))' in parents and trashed = false")
    }

    public func download(_ fileID: String) async throws -> [UInt8] {
        try await send(request("GET", ["drive", "v3", "files", fileID], [("alt", "media")]), maxBytes: maxFileBytes)
    }

    public func create(in folderID: String, name: String, content: [UInt8]) async throws -> DriveFile {
        let metadata = JSONObject([
            ("name", .string(name)), ("parents", .array([.string(folderID)])),
            ("mimeType", .string("application/json")),
        ])
        // One request for metadata and content: Drive's "multipart" upload.
        let boundary = "sonic-\(UUID().uuidString)"
        var body = Data()
        for part in [Array(CanonicalJSON.write(metadata).utf8), content] {
            body.append(contentsOf: "--\(boundary)\r\nContent-Type: \(Self.jsonType)\r\n\r\n".utf8)
            body.append(contentsOf: part)
            body.append(contentsOf: "\r\n".utf8)
        }
        body.append(contentsOf: "--\(boundary)--\r\n".utf8)
        var upload = request(
            "POST", ["upload", "drive", "v3", "files"], [("uploadType", "multipart"), ("fields", Self.fileFields)])
        upload.setValue("multipart/related; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        upload.httpBody = body
        return try Self.file(from: try await sendJSON(upload))
    }

    public func update(_ fileID: String, content: [UInt8]) async throws -> DriveFile {
        var upload = request(
            "PATCH", ["upload", "drive", "v3", "files", fileID], [("uploadType", "media"), ("fields", Self.fileFields)])
        upload.setValue(Self.jsonType, forHTTPHeaderField: "Content-Type")
        upload.httpBody = Data(content)
        return try Self.file(from: try await sendJSON(upload))
    }

    public func trash(_ fileID: String) async throws {
        _ = try await sendJSON(
            request(
                "PATCH", ["drive", "v3", "files", fileID], [("fields", "id")],
                json: JSONObject([("trashed", .bool(true))])))
    }

    public func accountEmail() async throws -> String? {
        try await sendJSON(request("GET", ["drive", "v3", "about"], [("fields", "user(emailAddress)")]))["user"]?
            .objectValue?.string("emailAddress")
    }

    public func serverClockOffset() -> Int64? { clockOffset.withLock { $0 } }

    /// Every page of a files.list query, oldest first (ties by id, so every device picks the same one).
    private func list(_ query: String) async throws -> [DriveFile] {
        var files: [DriveFile] = []
        var pageToken: String?
        repeat {
            var parameters = [
                ("q", query), ("spaces", "drive"), ("orderBy", "createdTime"), ("pageSize", "1000"),
                ("fields", "nextPageToken,files(\(Self.fileFields))"),
            ]
            if let pageToken { parameters.append(("pageToken", pageToken)) }
            let page = try await sendJSON(request("GET", ["drive", "v3", "files"], parameters))
            files += try (page.array("files") ?? []).map { value in
                guard let file = value.objectValue else { throw DriveError.malformed("a file is not an object") }
                return try Self.file(from: file)
            }
            pageToken = page.string("nextPageToken")
        } while pageToken != nil
        return files.sorted { lhs, rhs in
            // Undated files last.
            let (left, right) = (lhs.createdTime ?? .last, rhs.createdTime ?? .last)
            return left != right ? left < right : ExactString(lhs.id) < ExactString(rhs.id)
        }
    }

    // MARK: - Requests

    private func request(
        _ method: String, _ path: [String], _ query: [(String, String)], json: JSONObject? = nil
    ) -> URLRequest {
        var url = baseURL
        for component in path { url.append(component: component) }
        var components = URLComponents(url: url, resolvingAgainstBaseURL: false)!
        components.queryItems = query.map { URLQueryItem(name: $0.0, value: $0.1) }
        // URLComponents leaves "+" alone, and servers read it as a space.
        components.percentEncodedQuery = components.percentEncodedQuery?.replacing("+", with: "%2B")
        var request = URLRequest(url: components.url!)
        request.httpMethod = method
        if let json {
            request.setValue(Self.jsonType, forHTTPHeaderField: "Content-Type")
            request.httpBody = Data(CanonicalJSON.write(json).utf8)
        }
        return request
    }

    private func sendJSON(_ request: URLRequest) async throws -> JSONObject {
        let body = try await send(request, maxBytes: Self.maxAnswerBytes)
        guard let object = try? StrictJSONParser.parse(body).objectValue else {
            throw DriveError.malformed("Drive's answer is not a JSON object")
        }
        return object
    }

    /// Sends with a token; on a 401, once more with a fresh one. Returns the body of a 2xx answer.
    private func send(_ request: URLRequest, maxBytes: Int) async throws -> [UInt8] {
        var token = try await tokens.token()
        var answer = try await execute(request, token: token, maxBytes: maxBytes)
        if answer.status == 401 {
            SonicLog.drive.info("Drive refused the token; trying a fresh one")
            await tokens.invalidate(token)
            token = try await tokens.token()
            answer = try await execute(request, token: token, maxBytes: maxBytes)
            if answer.status == 401 {
                await tokens.invalidate(token)
                throw DriveError.signInRequired("Drive refused a fresh sign-in")
            }
        }
        guard (200..<300).contains(answer.status) else { throw Self.failure(answer) }
        return answer.body
    }

    private func execute(_ request: URLRequest, token: String, maxBytes: Int) async throws -> GoogleAnswer {
        var request = request
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let answer = try await http.send(request, maxBytes: maxBytes)
        if let offset = answer.clockOffset { clockOffset.withLock { $0 = offset } }
        return answer
    }

    // MARK: - Reading answers

    /// Drive's error answer: `{"error": {"message", "errors": [{"reason"}]}}`.
    private static func failure(_ answer: GoogleAnswer) -> DriveError {
        let error = (try? StrictJSONParser.parse(answer.body))?.objectValue?["error"]?.objectValue
        let message = error?.string("message") ?? "Drive answered \(answer.status)"
        let reason = error?.array("errors")?.first?.objectValue?.string("reason")
        SonicLog.drive.warning(
            "Drive answered \(answer.status) (\(reason ?? "no reason", privacy: .public)): \(message, privacy: .public)"
        )
        switch (answer.status, reason) {
        case (429, _): return .rateLimited(retryAfterSeconds: answer.retryAfterSeconds)
        case (403, let reason?) where rateLimitReasons.contains(reason):
            return .rateLimited(retryAfterSeconds: answer.retryAfterSeconds)
        case (403, "insufficientPermissions"): return .signInRequired("Drive access was not granted")
        case (404, _): return .notFound(message)
        case (500..., _): return .unavailable("Drive answered \(answer.status)")
        default: return .refused(status: answer.status, reason: reason, message: message)
        }
    }

    private static func file(from object: JSONObject) throws -> DriveFile {
        guard let id = object.string("id") else { throw DriveError.malformed("a file has no id") }
        return DriveFile(
            id: id, name: object.string("name") ?? "", md5: object.string("md5Checksum"),
            createdTime: object.string("createdTime").flatMap { try? Timestamps.parse($0) },
            trashed: object["trashed"]?.boolValue ?? false)
    }

    /// Drive's query language quotes with ' and escapes with a backslash.
    static func quote(_ text: String) -> String {
        text.replacing("\\", with: "\\\\").replacing("'", with: "\\'")
    }
}
