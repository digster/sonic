import Foundation

/// Where a download stands (`Download.state`).
public enum DownloadState: String, Sendable, CaseIterable {
    /// Waiting for its turn.
    case queued
    case downloading
    case done
    /// Gave up; `Download.error` says why. Downloading again starts over.
    case failed
}

/// The folder downloaded episodes live in: `Downloads` in the app's
/// Application Support folder (inside the sandbox container). Not Caches: the
/// system may empty Caches, and a download is kept to be there offline.
///
/// Records name their file only (`Download.fileName`), so they still hold if
/// the folder moves.
public struct DownloadFolder: Sendable {
    public let url: URL

    public init(url: URL) {
        self.url = url
    }

    /// The app's own folder, made if it is missing.
    public static func standard() throws -> DownloadFolder {
        let support = try FileManager.default.url(
            for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        let folder = DownloadFolder(url: support.appending(path: "Downloads", directoryHint: .isDirectory))
        try folder.create()
        return folder
    }

    /// Makes the folder if it is missing.
    public func create() throws {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    /// Where a file of this name lives.
    public func file(named name: String) -> URL {
        url.appending(path: name, directoryHint: .notDirectory)
    }

    /// The file of this name, if it exists.
    public func existingFile(named name: String) -> URL? {
        let file = file(named: name)
        return FileManager.default.fileExists(atPath: file.path(percentEncoded: false)) ? file : nil
    }
}
