import Foundation
import SonicModel
import SwiftData
import Synchronization
import Testing

@testable import SonicLibrary

/// Answers download requests from a table, per address, and counts them.
final class StubDownloads: URLProtocol {
    enum Answer: Sendable {
        case file(status: Int, type: String, body: Data)
        case failure(URLError.Code)
    }

    private static let table = Mutex<[String: Answer]>([:])
    private static let counts = Mutex<[String: Int]>([:])

    static func answer(_ url: String, _ answer: Answer) { table.withLock { $0[url] = answer } }
    static func requests(to url: String) -> Int { counts.withLock { $0[url] ?? 0 } }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let url = request.url?.absoluteString ?? ""
        Self.counts.withLock { $0[url, default: 0] += 1 }
        switch Self.table.withLock({ $0[url] }) {
        case .file(let status, let type, let body)?:
            let response = HTTPURLResponse(
                url: request.url!, statusCode: status, httpVersion: "HTTP/1.1",
                headerFields: ["Content-Type": type, "Content-Length": "\(body.count)"])!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: body)
            client?.urlProtocolDidFinishLoading(self)
        case .failure(let code)?:
            client?.urlProtocol(self, didFailWithError: URLError(code))
        case nil:
            client?.urlProtocol(self, didFailWithError: URLError(.cannotFindHost))
        }
    }

    override func stopLoading() {}
}

/// Downloads: the records' rules and the transfers, over a stub network.
@Suite("Downloads")
@MainActor
struct DownloadTests {
    let feedURL = "https://feeds.example.com/copper"
    let fixture: Fixture
    let folder: DownloadFolder
    let downloader: Downloader
    /// Each test's own host, so the stub's table is not shared between tests.
    let host = "cdn-\(UUID().uuidString.prefix(8).lowercased()).example.com"

    init() throws {
        folder = DownloadFolder(
            url: FileManager.default.temporaryDirectory.appending(path: "sonic-downloads-\(UUID().uuidString)"))
        try folder.create()
        fixture = try Fixture(downloadFolder: folder)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubDownloads.self]
        let defaults = UserDefaults(suiteName: "sonic-downloads-\(UUID().uuidString)")!
        downloader = Downloader(
            library: fixture.library, folder: folder, settings: DownloadSettings(defaults: defaults),
            configuration: configuration, retryDelay: { _ in .zero })
    }

    private func follow(_ items: [Item] = [Item("a"), Item("b", daysAgo: 3), Item("c", daysAgo: 10)]) async {
        fixture.transport.serve(feedURL, rss(items: items, audioHost: host))
        _ = await fixture.library.follow(feedURL)
    }

    private var showID: String { PodcastID.of(feedURL: feedURL).value }
    private func ref(_ guid: String) -> EpisodeRef { EpisodeRef(showID: showID, guid: guid) }
    private func audio(_ guid: String) -> String { "https://\(host)/\(guid).mp3" }

    private func record(_ guid: String) throws -> Download? {
        let showID = showID
        return try fixture.read { context in
            try context.fetch(
                FetchDescriptor<Download>(predicate: #Predicate { $0.showID == showID && $0.episodeGuid == guid })
            ).first
        }
    }

    @Test("a download lands in the folder whole, and the episode then plays from it")
    func download() async throws {
        await follow()
        let body = Data(repeating: 7, count: 50_000)
        StubDownloads.answer(audio("a"), .file(status: 200, type: "audio/mpeg", body: body))

        await downloader.download(ref("a"))
        await downloader.idle()

        let row = try #require(try record("a"))
        #expect(row.state == DownloadState.done.rawValue)
        #expect(row.bytesDone == 50_000)
        #expect(row.finishedAt != nil)
        #expect(try Data(contentsOf: folder.file(named: row.fileName)) == body)
        #expect(downloader.progress[ref("a")] == nil)
        #expect(await fixture.library.playable(ref("a"))?.isDownloaded == true)

        await downloader.download(ref("a"))
        await downloader.idle()
        #expect(StubDownloads.requests(to: audio("a")) == 1)
    }

    @Test("a web page or an error status fails at once, with no file")
    func refused() async throws {
        await follow()
        StubDownloads.answer(
            audio("a"), .file(status: 200, type: "text/html; charset=utf-8", body: Data("<html>".utf8)))
        StubDownloads.answer(audio("b"), .file(status: 404, type: "text/plain", body: Data()))

        await downloader.download(ref("a"))
        await downloader.download(ref("b"))
        await downloader.idle()

        #expect(try record("a")?.state == DownloadState.failed.rawValue)
        #expect(try record("a")?.error == "The server sent a web page, not audio.")
        #expect(try record("b")?.error == "The server answered 404.")
        #expect(StubDownloads.requests(to: audio("a")) == 1)
        #expect(StubDownloads.requests(to: audio("b")) == 1)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.url.path(percentEncoded: false)).isEmpty)
    }

    @Test("a network failure is tried three times, then recorded")
    func retries() async throws {
        await follow()
        StubDownloads.answer(audio("a"), .failure(.networkConnectionLost))
        await downloader.download(ref("a"))
        await downloader.idle()
        #expect(StubDownloads.requests(to: audio("a")) == Downloader.attempts)
        #expect(try record("a")?.error == "No internet connection.")

        StubDownloads.answer(audio("a"), .file(status: 200, type: "audio/mpeg", body: Data([1])))
        await downloader.download(ref("a"))
        await downloader.idle()
        #expect(try record("a")?.state == DownloadState.done.rawValue)
    }

    @Test("removing deletes the file and the record")
    func remove() async throws {
        await follow()
        StubDownloads.answer(audio("a"), .file(status: 200, type: "audio/mpeg", body: Data([1, 2])))
        await downloader.download(ref("a"))
        await downloader.idle()
        let name = try #require(try record("a")?.fileName)

        await downloader.remove(ref("a"))
        #expect(try record("a") == nil)
        #expect(folder.existingFile(named: name) == nil)
        #expect(await fixture.library.playable(ref("a"))?.isDownloaded == false)
    }

    @Test("a played download goes, unless it was downloaded after playing")
    func removePlayed() async throws {
        await follow()
        for guid in ["a", "b"] {
            StubDownloads.answer(audio(guid), .file(status: 200, type: "audio/mpeg", body: Data([1])))
        }
        await downloader.download(ref("a"))
        await downloader.idle()
        fixture.clock.advance(minutes: 1)
        try await fixture.library.setPlayed(ref("a"), true)
        try await fixture.library.setPlayed(ref("b"), true)
        fixture.clock.advance(minutes: 1)
        await downloader.download(ref("b"))
        await downloader.idle()

        #expect(await fixture.library.removePlayedDownloads() == 1)
        #expect(try record("a") == nil)
        #expect(try record("b")?.state == DownloadState.done.rawValue)
    }

    @Test("automatic downloads take a week's new episodes, as each show or Settings says")
    func automatic() async throws {
        await follow([Item("old", daysAgo: 30)])
        fixture.transport.serve(
            feedURL,
            rss(
                items: [
                    Item("new1", daysAgo: 1), Item("new2", daysAgo: 2), Item("stale", daysAgo: 9),
                    Item("old", daysAgo: 30),
                ],
                audioHost: host))
        let results = await fixture.library.refreshAll()
        let library = fixture.library

        #expect(await library.automaticDownloads(after: results, fallback: .off).isEmpty)
        #expect(await library.automaticDownloads(after: results, fallback: .latest) == [ref("new1")])
        #expect(await library.automaticDownloads(after: results, fallback: .all) == [ref("new1"), ref("new2")])

        let id = showID
        try fixture.write { context in
            let show = try context.fetch(FetchDescriptor<Show>(predicate: #Predicate { $0.showID == id })).first
            show?.autoDownload = "off"
        }
        #expect(await library.automaticDownloads(after: results, fallback: .all).isEmpty)
    }

    @Test("records and files are brought back in step")
    func reconcile() async throws {
        await follow()
        StubDownloads.answer(audio("a"), .file(status: 200, type: "audio/mpeg", body: Data([1])))
        await downloader.download(ref("a"))
        await downloader.idle()
        let name = try #require(try record("a")?.fileName)
        try Data([9]).write(to: folder.file(named: "stray.mp3"))

        await fixture.library.reconcileDownloads()
        #expect(folder.existingFile(named: "stray.mp3") == nil)
        #expect(folder.existingFile(named: name) != nil)

        try FileManager.default.removeItem(at: folder.file(named: name))
        await fixture.library.reconcileDownloads()
        #expect(try record("a") == nil)
    }

    @Test("files are named by show and a hash of the key, with the address's extension")
    func fileNames() {
        let ref = EpisodeRef(showID: "s", guid: "a")
        let name = DownloadRules.fileName(for: ref, url: "https://cdn.example.com/path/Ep1.MP3?token=1#x")
        #expect(name.hasPrefix("s-"))
        #expect(name.hasSuffix(".mp3"))
        #expect(name.count == "s-".count + 24 + ".mp3".count)
        #expect(DownloadRules.fileName(for: ref, url: "https://cdn.example.com/listen").hasSuffix(".audio"))
        #expect(DownloadRules.fileName(for: ref, url: "https://cdn.example.com/a.mp3%20x").hasSuffix(".audio"))
    }
}
