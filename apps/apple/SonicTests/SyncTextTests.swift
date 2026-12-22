import Foundation
import SonicLibrary
import SwiftData
import Testing

@testable import Sonic

/// What Drive sync says, and what the app does around it; the rules themselves
/// are SonicKit's (`SyncCoordinatorTests`).
@MainActor
@Suite("Drive sync in the app")
struct SyncTextTests {
    private func model() throws -> AppModel {
        let container = try ModelContainer.library(.inMemory)
        let library = Library(container: container)
        let defaults = try #require(UserDefaults(suiteName: "sonic-app-tests-\(UUID().uuidString)"))
        return AppModel(
            container: container, library: library, refresher: Refresher(library: library, defaults: defaults),
            search: .offline(), player: .forTests(library, defaults: defaults),
            downloads: Downloader(
                library: library, folder: try AppModel.temporaryDownloads(),
                settings: DownloadSettings(defaults: defaults)),
            sync: .offline(library), isTestHost: true)
    }

    @Test("a merge's counts read as people say them")
    func counts() {
        #expect(SyncText.counts(SyncCounts()) == "nothing new")
        #expect(SyncText.counts(SyncCounts(shows: 1, progress: 1)) == "1 show, progress for 1 episode")
        #expect(
            SyncText.counts(SyncCounts(shows: 37, savedEpisodes: 2, playlists: 3, progress: 40, historyEntries: 1))
                == "37 shows, 2 saved episodes, 3 playlists, progress for 40 episodes, 1 history entry")
        #expect(SyncText.issue(.emptyLibrary(showsHere: 1)).contains("the 1 show"))
        #expect(SyncText.issue(.emptyLibrary(showsHere: 4)).contains("all 4 shows"))
    }

    @Test("without Drive, connecting asks for the client file, and quitting does not wait")
    func notConnected() async throws {
        let model = try model()
        #expect(SyncText.attention(model.sync) == nil)
        #expect(!model.needsTimeToQuit)
        #expect(await !model.sync.connect())
        #expect(await model.sync.sync(.manual) == .notConnected)
        await model.prepareToQuit()
    }

    @Test("a file that is not a client says so in Settings; one that cannot be read, in an alert")
    func clientFile() async throws {
        let model = try model()
        let file = FileManager.default.temporaryDirectory.appending(path: "client-\(UUID().uuidString).json")
        try Data("{}".utf8).write(to: file)
        await model.connectDrive(clientFile: file)
        #expect(model.sync.connectError?.contains("not a Google client file") == true)
        #expect(model.notice == nil)
        try FileManager.default.removeItem(at: file)
        await model.connectDrive(clientFile: file)
        #expect(model.notice?.title == "The file could not be read")
    }
}
