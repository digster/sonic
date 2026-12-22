import AppKit
import Foundation
import SonicDrive
import SonicLibrary

extension SyncCoordinator {
    /// The app's Drive sync: Google's sign-in in the default browser, the real
    /// Drive, and the cache of Drive's files in Application Support. `clock` is
    /// the one `library` stamps its changes with.
    static func google(_ library: Library, clock: CorrectedClock, defaults: UserDefaults) -> SyncCoordinator {
        let access = GoogleAccess { page in
            await MainActor.run { NSWorkspace.shared.open(page) }
        }
        return SyncCoordinator(
            library: library, drive: DriveRestClient(tokens: access), access: access,
            cache: SyncCache(directory: .applicationSupportDirectory.appending(path: "drive-sync")), clock: clock,
            generatedBy: AppInfo.generatedBy, defaults: defaults)
    }

    /// Sync that is not connected and never can be, for tests and previews: it
    /// touches neither the network nor the Keychain, and remembers nothing.
    static func offline(_ library: Library) -> SyncCoordinator {
        let name = "sonic-offline-\(UUID().uuidString)"
        return SyncCoordinator(
            library: library, drive: NoDrive(), access: NoDrive(),
            cache: SyncCache(directory: .temporaryDirectory.appending(path: name)), clock: CorrectedClock(),
            generatedBy: AppInfo.generatedBy, defaults: UserDefaults(suiteName: name) ?? .standard)
    }
}

/// A Drive and a Google that are not there.
private nonisolated struct NoDrive: DriveAPI, DriveAccess {
    private let error = DriveError.unavailable("offline")

    func hasClient() async throws -> Bool { false }
    func setClient(_ client: OAuthClient) async throws { throw error }
    func signIn() async throws { throw error }
    func signOut() async {}
    func token() async throws -> String { throw error }
    func invalidate(_ token: String) async {}

    func findFolder(named name: String) async throws -> DriveFile? { throw error }
    func createFolder(named name: String) async throws -> DriveFile { throw error }
    func file(_ id: String) async throws -> DriveFile { throw error }
    func files(in folderID: String) async throws -> [DriveFile] { throw error }
    func download(_ fileID: String) async throws -> [UInt8] { throw error }
    func create(in folderID: String, name: String, content: [UInt8]) async throws -> DriveFile { throw error }
    func update(_ fileID: String, content: [UInt8]) async throws -> DriveFile { throw error }
    func trash(_ fileID: String) async throws { throw error }
    func accountEmail() async throws -> String? { throw error }
    func serverClockOffset() -> Int64? { nil }
}
