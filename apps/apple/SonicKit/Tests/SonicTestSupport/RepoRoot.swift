import Foundation

/// The repository root, found from this source file's own path, so every test
/// reads the shared fixtures (schema/fixtures, fixtures/feeds) in place, as the
/// Android and Python tests do. Builds always run inside the repository.
public enum RepoRoot {
    public static let url: URL = {
        var folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        while folder.path != "/" {
            if FileManager.default.fileExists(atPath: folder.appendingPathComponent("schema/README.md").path) {
                return folder
            }
            folder.deleteLastPathComponent()
        }
        fatalError("no schema/README.md above \(#filePath): the tests must run inside the repository")
    }()

    /// A file or folder under the root, by relative path.
    public static func path(_ relative: String) -> URL {
        url.appendingPathComponent(relative)
    }

    public static func bytes(_ relative: String) throws -> [UInt8] {
        Array(try Data(contentsOf: path(relative)))
    }
}
