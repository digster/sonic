import Foundation
import SonicDriveTestSupport
import SonicModel
import SonicWebTestSupport
import Synchronization
import Testing

@testable import SonicDrive

/// Hands out tokens in order (the last one repeats) and remembers which were dropped.
private final class FakeTokens: AccessTokens {
    private let state: Mutex<(queue: [String], invalidated: [String])>

    init(_ tokens: String...) { state = Mutex((tokens, [])) }

    var invalidated: [String] { state.withLock { $0.invalidated } }

    func token() async throws -> String {
        state.withLock { $0.queue.count > 1 ? $0.queue.removeFirst() : $0.queue[0] }
    }

    func invalidate(_ token: String) async { state.withLock { $0.invalidated.append(token) } }
}

/// The phone's `DriveRestClientTest`, over the same kind of fake server.
@Suite("Drive's REST API")
struct DriveRestClientTests {
    private let server = FakeDriveServer()
    private let url: URL
    private let client: DriveRestClient

    init() {
        url = server.start()
        client = Self.client(FakeTokens("good"), url)
    }

    private static func client(_ tokens: FakeTokens, _ url: URL, maxFileBytes: Int = 1 << 20) -> DriveRestClient {
        DriveRestClient(
            tokens: tokens, configuration: HandlerURLProtocol.configuration(), baseURL: url, maxFileBytes: maxFileBytes)
    }

    /// The error a call fails with.
    private func failure(_ body: () async throws -> Void) async -> DriveError? {
        do {
            try await body()
            Issue.record("expected a failure")
            return nil
        } catch {
            return error as? DriveError
        }
    }

    @Test("a created folder is found by name, and quotes in a name are escaped")
    func folders() async throws {
        #expect(try await client.findFolder(named: "Sonic") == nil)
        let created = try await client.createFolder(named: "Sonic")
        let odd = try await client.createFolder(named: "It's \\ odd + more")

        #expect(try await client.findFolder(named: "Sonic") == created)
        #expect(try await client.findFolder(named: "It's \\ odd + more")?.id == odd.id)
    }

    @Test("the oldest of two folders with the name wins")
    func oldestFolder() async throws {
        let first = try await client.createFolder(named: "Sonic")
        _ = try await client.createFolder(named: "Sonic")
        #expect(try await client.findFolder(named: "Sonic")?.id == first.id)
    }

    @Test("a file is created in the folder in one multipart request, then read back")
    func create() async throws {
        let folder = try await client.createFolder(named: "Sonic")
        let content = Array("{\"schemaVersion\": 1, \"title\": \"Café\"}\n".utf8)

        let file = try await client.create(in: folder.id, name: "subscriptions.json", content: content)

        #expect(file.name == "subscriptions.json")
        #expect(file.md5 == InMemoryDrive.md5(content))
        #expect(server.drive.read(folder.id, "subscriptions.json") == content)
        #expect(try await client.download(file.id) == content)
        let upload = try #require(server.requests.last { $0.method == "POST" })
        #expect(upload.headers["User-Agent"] == UserAgent.sonic)
        #expect(server.requests.count { $0.method == "POST" } == 2)  // the folder, then the file
    }

    @Test("an update replaces the content and its checksum")
    func update() async throws {
        let folder = try await client.createFolder(named: "Sonic")
        let file = try await client.create(in: folder.id, name: "saved.json", content: Array("a".utf8))

        let updated = try await client.update(file.id, content: Array("b".utf8))

        #expect(updated.id == file.id)
        #expect(updated.md5 != file.md5)
        #expect(try await client.download(file.id) == Array("b".utf8))
    }

    @Test("a listing follows every page and leaves out the bin")
    func paging() async throws {
        let folder = try await client.createFolder(named: "Sonic")
        let names = (1...5).map { "history-202\($0).json" }
        for name in names { _ = try await client.create(in: folder.id, name: name, content: Array("{}".utf8)) }
        let binned = try await client.create(in: folder.id, name: "old.json", content: Array("{}".utf8))
        try await client.trash(binned.id)

        #expect(try await client.files(in: folder.id).map(\.name) == names)
        #expect(try await client.file(binned.id).trashed)
        #expect(server.requests.count { $0.query("pageToken") != nil } == 2)
    }

    @Test("a refused token is dropped and the request repeated with a fresh one")
    func staleToken() async throws {
        let tokens = FakeTokens("stale", "good")
        _ = try await Self.client(tokens, url).createFolder(named: "Sonic")
        #expect(tokens.invalidated == ["stale"])
        #expect(server.drive.calls == ["createFolder"])
    }

    @Test("a fresh token refused as well asks for sign-in")
    func refusedToken() async throws {
        server.setValidToken("never")
        let tokens = FakeTokens("one", "two")
        let error = await failure { _ = try await Self.client(tokens, url).findFolder(named: "Sonic") }
        guard case .signInRequired = error else {
            Issue.record("got \(String(describing: error))")
            return
        }
        #expect(tokens.invalidated == ["one", "two"])
    }

    @Test("rate limits are retryable, with Retry-After when Drive gives one")
    func rateLimits() async throws {
        server.queue(.error(403, "userRateLimitExceeded", "slow down"))
        #expect(
            await failure { _ = try await client.findFolder(named: "Sonic") } == .rateLimited(retryAfterSeconds: nil))
        server.queue(FakeAnswer(status: 429, headers: ["Retry-After": "30"]))
        let limited = await failure { _ = try await client.findFolder(named: "Sonic") }
        #expect(limited == .rateLimited(retryAfterSeconds: 30))
        #expect(limited?.isRetryable == true)
    }

    @Test("a Cloud project without the Drive API is refused, not retried")
    func apiOff() async throws {
        server.queue(.error(403, "accessNotConfigured", "Drive API has not been used"))
        let refused = await failure { _ = try await client.findFolder(named: "Sonic") }
        #expect(
            refused
                == .refused(status: 403, reason: "accessNotConfigured", message: "Drive API has not been used"))
        #expect(refused?.isRetryable == false)
    }

    @Test("access that was not granted asks for sign-in")
    func missingScope() async throws {
        server.queue(.error(403, "insufficientPermissions", "Insufficient Permission"))
        #expect(
            await failure { _ = try await client.findFolder(named: "Sonic") }
                == .signInRequired("Drive access was not granted"))
    }

    @Test("server errors and a lost network are retryable; a missing file is not found")
    func unavailable() async throws {
        server.queue(FakeAnswer(status: 503))
        #expect(await failure { _ = try await client.findFolder(named: "Sonic") }?.isRetryable == true)
        guard case .notFound = await failure({ _ = try await client.file("missing") }) else {
            Issue.record("expected not found")
            return
        }
        server.goDown()
        #expect(await failure { _ = try await client.findFolder(named: "Sonic") }?.isRetryable == true)
    }

    @Test("an answer that is not JSON, or a download over the cap, is malformed")
    func malformed() async throws {
        server.queue(FakeAnswer(body: Array("<html>".utf8)))
        guard case .malformed = await failure({ _ = try await client.findFolder(named: "Sonic") }) else {
            Issue.record("expected malformed")
            return
        }
        let folder = try await client.createFolder(named: "Sonic")
        let file = try await client.create(in: folder.id, name: "progress.json", content: Array("0123456789".utf8))
        let small = Self.client(FakeTokens("good"), url, maxFileBytes: 9)
        guard case .malformed = await failure({ _ = try await small.download(file.id) }) else {
            Issue.record("expected malformed")
            return
        }
    }

    @Test("Google's clock offset comes from the Date header")
    func clock() async throws {
        #expect(client.serverClockOffset() == nil)
        server.setClockAhead(3600)
        _ = try await client.findFolder(named: "Sonic")
        let offset = try #require(client.serverClockOffset())
        #expect((3_598_000...3_602_000).contains(offset))
        #expect(
            GoogleHTTP.httpDate("Tue, 22 Dec 2026 14:14:34 GMT")
                == Instant(year: 2026, month: 12, day: 22, hour: 14, minute: 14, second: 34))
        #expect(GoogleHTTP.httpDate("yesterday") == nil)
    }

    @Test("the account's address comes from about")
    func account() async throws {
        #expect(try await client.accountEmail() == "owner@example.com")
    }

    @Test("a cancelled request is a cancellation, not a failure")
    func cancelled() async throws {
        server.drive.before("findFolder") { try? await Task.sleep(for: .milliseconds(300)) }
        let task = Task { try await client.findFolder(named: "Sonic") }
        try await Task.sleep(for: .milliseconds(50))
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
    }
}
