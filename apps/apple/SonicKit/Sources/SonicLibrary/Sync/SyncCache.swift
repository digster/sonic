import CryptoKit
import Foundation
import SonicSync

/// The last copy of each Drive file this Mac read or wrote. A file whose
/// checksum on Drive still matches the copy is not downloaded again (plan, "How
/// sync works"). Also keeps each file's unknown top-level fields, which belong
/// to no table.
///
/// Plain files rather than database rows: losing the cache only costs a
/// download. The phone's `SyncCache`.
public actor SyncCache {
    private let directory: URL
    private var files: URL { directory.appending(component: "files") }

    public init(directory: URL) {
        self.directory = directory
    }

    /// The bytes last seen for `driveID`, if Drive's checksum is still `md5`.
    func content(of driveID: String, md5: String?) -> [UInt8]? {
        guard let md5, let stored = read(md5File(driveID)), stored == Array(md5.utf8) else { return nil }
        return read(contentFile(driveID))
    }

    func store(_ content: [UInt8], for driveID: String, md5: String?) throws {
        // The old checksum goes first: a crash between the two writes must not
        // leave it vouching for the new content.
        try? FileManager.default.removeItem(at: md5File(driveID))
        try write(content, to: contentFile(driveID))
        if let md5 { try write(Array(md5.utf8), to: md5File(driveID)) }
    }

    /// Forgets the copies of files not in `driveIDs`: gone from Drive, or replaced.
    func retain(_ driveIDs: Set<String>) {
        let keep = Set(driveIDs.map(Self.safeName))
        let stored = (try? FileManager.default.contentsOfDirectory(at: files, includingPropertiesForKeys: nil)) ?? []
        for file in stored where !keep.contains(file.deletingPathExtension().lastPathComponent) {
            try? FileManager.default.removeItem(at: file)
        }
    }

    /// The unknown top-level fields of the file called `name`, from the last sync.
    func topLevel(of name: String) -> JSONObject? {
        read(topLevelFile(name)).flatMap { try? StrictJSONParser.parse($0).objectValue }
    }

    func setTopLevel(_ fields: JSONObject, of name: String) throws {
        if fields.isEmpty {
            try? FileManager.default.removeItem(at: topLevelFile(name))
        } else {
            try write(Array(CanonicalJSON.write(fields).utf8), to: topLevelFile(name))
        }
    }

    /// Which version of a transcript this Mac sent last (`DigestRecord.changedAt`).
    func sentVersion(of name: String) -> String? {
        read(sentFile(name)).map { String(decoding: $0, as: UTF8.self) }
    }

    func setSentVersion(_ version: String, of name: String) throws {
        try write(Array(version.utf8), to: sentFile(name))
    }

    /// Forgets everything: on disconnecting, or connecting to another folder.
    func clear() {
        try? FileManager.default.removeItem(at: directory)
    }

    private func topLevelFile(_ name: String) -> URL { directory.appending(component: "top-\(name)") }
    private func sentFile(_ name: String) -> URL { directory.appending(components: "sent", name) }
    private func contentFile(_ id: String) -> URL { files.appending(component: "\(Self.safeName(id)).json") }
    private func md5File(_ id: String) -> URL { files.appending(component: "\(Self.safeName(id)).md5") }

    private func read(_ file: URL) -> [UInt8]? {
        (try? Data(contentsOf: file)).map(Array.init)
    }

    /// Atomically, so a crash never leaves half a file.
    private func write(_ content: [UInt8], to file: URL) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(content).write(to: file, options: .atomic)
    }

    /// Drive ids are letters, digits, - and _; anything else is hashed rather than trusted as a file name.
    private static func safeName(_ id: String) -> String {
        let isPlain =
            (1...100).contains(id.utf8.count)
            && id.utf8.allSatisfy { byte in
                switch byte {
                case UInt8(ascii: "A")...UInt8(ascii: "Z"), UInt8(ascii: "a")...UInt8(ascii: "z"),
                    UInt8(ascii: "0")...UInt8(ascii: "9"), UInt8(ascii: "-"), UInt8(ascii: "_"):
                    true
                default: false
                }
            }
        return isPlain ? id : SHA256.hash(data: Data(id.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}
