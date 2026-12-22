import Foundation
import SonicDrive
import SonicDriveTestSupport
import SonicModel
import SonicSync
import SonicWebTestSupport
import Synchronization

extension FakeAnswer {
    /// Drive's error shape.
    static func error(_ status: Int, _ reason: String, _ message: String) -> FakeAnswer {
        json(
            JSONObject([
                (
                    "error",
                    .object(
                        JSONObject([
                            ("code", .number(.of(status))), ("message", .string(message)),
                            ("errors", .array([.object(JSONObject([("reason", .string(reason))]))])),
                        ]))
                )
            ]), status: status)
    }
}

/// Drive's REST API, as far as Sonic uses it, served from an `InMemoryDrive`
/// (the plan's "fake Drive server for the HTTP layer"): it checks the bearer
/// token, reads the two queries Sonic sends and multipart uploads, pages lists
/// two at a time, and dates every answer.
final class FakeDriveServer: Sendable {
    private struct State {
        var queued: [FakeAnswer] = []
        var requests: [SeenRequest] = []
        var validToken = "good"
        var clockAhead: TimeInterval = 0
        var isDown = false
    }

    let drive = InMemoryDrive()
    private let state = Mutex(State())
    private let pageSize = 2

    var requests: [SeenRequest] { state.withLock { $0.requests } }

    /// Answers the next request with `answer`, whatever it asks.
    func queue(_ answer: FakeAnswer) { state.withLock { $0.queued.append(answer) } }
    func setValidToken(_ token: String) { state.withLock { $0.validToken = token } }
    func setClockAhead(_ seconds: TimeInterval) { state.withLock { $0.clockAhead = seconds } }
    /// Makes every request fail as a lost network does.
    func goDown() { state.withLock { $0.isDown = true } }

    func start() -> URL {
        HandlerURLProtocol.serve { [self] in try await answer($0) }
    }

    private func answer(_ request: SeenRequest) async throws -> FakeAnswer {
        let (queued, token, ahead, isDown) = state.withLock { state in
            state.requests.append(request)
            let queued = state.queued.isEmpty ? nil : state.queued.removeFirst()
            return (queued, state.validToken, state.clockAhead, state.isDown)
        }
        if isDown { throw URLError(.notConnectedToInternet) }
        if let queued { return queued }
        guard request.headers["Authorization"] == "Bearer \(token)" else {
            return .error(401, "authError", "Invalid Credentials")
        }
        var answer: FakeAnswer
        do {
            answer = try await route(request)
        } catch DriveError.notFound(let message) {
            answer = .error(404, "notFound", message)
        }
        answer.headers["Date"] = Self.httpDate(Date().addingTimeInterval(ahead))
        return answer
    }

    private func route(_ request: SeenRequest) async throws -> FakeAnswer {
        let path = request.path
        switch (request.method, path.count) {
        case ("GET", _) where path == ["drive", "v3", "about"]:
            return .json(JSONObject([("user", .object(JSONObject([("emailAddress", .string(drive.email))])))]))
        case ("GET", 3) where path == ["drive", "v3", "files"]:
            return try await list(request.query("q") ?? "", pageToken: request.query("pageToken"))
        case ("GET", 4) where request.query("alt") == "media":
            return FakeAnswer(body: try await drive.download(path[3]))
        case ("GET", 4):
            return .json(Self.json(try await drive.file(path[3])))
        case ("POST", 3) where path == ["drive", "v3", "files"]:
            let metadata = try Self.parse(request.body)
            guard metadata.string("mimeType") == "application/vnd.google-apps.folder" else { break }
            return .json(Self.json(try await drive.createFolder(named: metadata.string("name")!)))
        case ("POST", 4) where request.query("uploadType") == "multipart":
            let (metadata, content) = try Self.multipart(request)
            let parent = metadata.array("parents")![0].stringValue!
            return .json(
                Self.json(try await drive.create(in: parent, name: metadata.string("name")!, content: content)))
        case ("PATCH", 5) where path[0] == "upload" && request.query("uploadType") == "media":
            return .json(Self.json(try await drive.update(path[4], content: request.body)))
        case ("PATCH", 4):
            guard try Self.parse(request.body)["trashed"] == .bool(true) else { break }
            try await drive.trash(path[3])
            return .json(JSONObject([("id", .string(path[3]))]))
        default:
            break
        }
        return .error(400, "badRequest", "not served: \(request.method) \(request.url)")
    }

    /// The two queries Sonic sends: a folder by name, and a folder's files.
    private func list(_ query: String, pageToken: String?) async throws -> FakeAnswer {
        let folder = #/name = '((?:[^'\\]|\\.)*)' and mimeType = '[^']+' and trashed = false/#
        let children = #/'([^']+)' in parents and trashed = false/#
        let all: [DriveFile]
        if let match = query.wholeMatch(of: folder) {
            let name = String(match.1).replacing("\\'", with: "'").replacing("\\\\", with: "\\")
            all = try await drive.findFolder(named: name).map { [$0] } ?? []
        } else if let match = query.wholeMatch(of: children) {
            all = try await drive.files(in: String(match.1))
        } else {
            return .error(400, "invalidQuery", "unexpected query: \(query)")
        }
        let start = pageToken.flatMap { Int($0) } ?? 0
        var page = JSONObject([
            ("files", .array(all.dropFirst(start).prefix(pageSize).map { .object(Self.json($0)) }))
        ])
        if start + pageSize < all.count { page["nextPageToken"] = .string("\(start + pageSize)") }
        return .json(page)
    }

    private static func json(_ file: DriveFile) -> JSONObject {
        var object = JSONObject([
            ("id", .string(file.id)), ("name", .string(file.name)), ("trashed", .bool(file.trashed)),
        ])
        object["md5Checksum"] = file.md5.map(JSONValue.string)
        object["createdTime"] = file.createdTime.map { .string($0.canonical) }
        return object
    }

    private static func parse(_ bytes: [UInt8]) throws -> JSONObject {
        guard let object = try StrictJSONParser.parse(bytes).objectValue else { throw URLError(.cannotParseResponse) }
        return object
    }

    /// The two parts of a `multipart/related` upload, split on its boundary.
    private static func multipart(_ request: SeenRequest) throws -> (JSONObject, [UInt8]) {
        let type = request.headers["Content-Type"] ?? ""
        guard type.hasPrefix("multipart/related; boundary=") else { throw URLError(.cannotParseResponse) }
        let boundary = type.dropFirst("multipart/related; boundary=".count)
        let text = String(decoding: request.body, as: UTF8.self)
        let parts = text.components(separatedBy: "--\(boundary)").dropFirst().dropLast().map { part in
            // Headers, a blank line, the content, and the line break before the next boundary.
            String(part.split(separator: "\r\n\r\n", maxSplits: 1)[1].dropLast(1))
        }
        guard parts.count == 2, text.hasSuffix("--\(boundary)--\r\n") else { throw URLError(.cannotParseResponse) }
        return (try parse(Array(parts[0].utf8)), Array(parts[1].utf8))
    }

    static func httpDate(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .gmt
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss 'GMT'"
        return formatter.string(from: date)
    }
}
