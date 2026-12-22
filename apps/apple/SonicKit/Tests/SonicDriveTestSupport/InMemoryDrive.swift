import CryptoKit
import Foundation
import SonicDrive
import SonicModel
import Synchronization

/// A Drive that lives in memory, for the sync engine's tests: folders, files
/// with MD5 checksums like Drive's, the bin, and failures on demand. Each
/// instance is one owner's Drive; two engines sharing one stand for two devices.
/// The phone's `InMemoryDrive`.
public final class InMemoryDrive: DriveAPI {
    private struct Entry {
        var file: DriveFile
        let parent: String?
        /// Nil for a folder.
        var content: [UInt8]?
    }

    private struct State {
        var entries: [Entry] = []
        var nextID = 1
        var tick: Int64 = 0
        var calls: [String] = []
        var failNext: DriveError?
        var clockOffset: Int64? = 0
        /// Runs before the next operation with this name, once.
        var before: [String: @Sendable () async throws -> Void] = [:]
    }

    private let state = Mutex(State())
    public let email: String

    public init(email: String = "owner@example.com") {
        self.email = email
    }

    // MARK: DriveAPI

    public func findFolder(named name: String) async throws -> DriveFile? {
        try await record("findFolder")
        return state.withLock { state in
            Self.oldestFirst(state.entries.filter { $0.content == nil && $0.file.name == name && !$0.file.trashed })
                .first
        }
    }

    public func createFolder(named name: String) async throws -> DriveFile {
        try await record("createFolder")
        return put(nil, name, nil)
    }

    public func file(_ id: String) async throws -> DriveFile {
        try await record("file")
        return try entry(id).file
    }

    public func files(in folderID: String) async throws -> [DriveFile] {
        try await record("list")
        return state.withLock { state in
            Self.oldestFirst(state.entries.filter { $0.parent == folderID && !$0.file.trashed })
        }
    }

    public func download(_ fileID: String) async throws -> [UInt8] {
        let entry = try entry(fileID)
        try await record("download:\(entry.file.name)")
        guard let content = entry.content else {
            throw DriveError.refused(status: 403, reason: "fileNotDownloadable", message: "a folder")
        }
        return content
    }

    public func create(in folderID: String, name: String, content: [UInt8]) async throws -> DriveFile {
        try await record("create:\(name)")
        return put(folderID, name, content)
    }

    public func update(_ fileID: String, content: [UInt8]) async throws -> DriveFile {
        try await record("update:\(try entry(fileID).file.name)")
        return try change(fileID) { entry in
            entry.content = content
            entry.file.md5 = Self.md5(content)
        }
    }

    public func trash(_ fileID: String) async throws {
        try await record("trash:\(try entry(fileID).file.name)")
        try change(fileID) { $0.file.trashed = true }
    }

    public func accountEmail() async throws -> String? {
        try await record("about")
        return email
    }

    public func serverClockOffset() -> Int64? { state.withLock { $0.clockOffset } }

    // MARK: Helpers for tests: what is stored, and changes made "by another device"

    /// Every operation, in order (`list`, `download:subscriptions.json`, …).
    public var calls: [String] { state.withLock { $0.calls } }

    public func clearCalls() { state.withLock { $0.calls = [] } }

    /// Thrown by the next operation, then cleared.
    public func failNext(with error: DriveError) { state.withLock { $0.failNext = error } }

    /// What `serverClockOffset` reports.
    public func setClockOffset(_ offset: Int64?) { state.withLock { $0.clockOffset = offset } }

    /// Runs `action` just before the next operation called `call`, once: a
    /// change that lands in the middle of a sync, or a request that hangs.
    public func before(_ call: String, _ action: @escaping @Sendable () async throws -> Void) {
        state.withLock { $0.before[call] = action }
    }

    /// A file's content by name in a folder, or nil.
    public func read(_ folderID: String, _ name: String) -> [UInt8]? {
        state.withLock { $0.entries.first { $0.parent == folderID && $0.file.name == name && !$0.file.trashed } }?
            .content
    }

    /// The names of the files in a folder, those in the bin included.
    public func names(in folderID: String) -> [String] {
        state.withLock { $0.entries.filter { $0.parent == folderID }.map(\.file.name) }
    }

    /// Writes a file as another device would, creating it when absent.
    @discardableResult
    public func write(_ folderID: String, _ name: String, _ content: String) -> DriveFile {
        let bytes = Array(content.utf8)
        let existing = state.withLock {
            $0.entries.first { $0.parent == folderID && $0.file.name == name && !$0.file.trashed }?.file.id
        }
        guard let existing else { return put(folderID, name, bytes) }
        return try! change(existing) { entry in
            entry.content = bytes
            entry.file.md5 = Self.md5(bytes)
        }
    }

    /// Adds a file even if one of that name exists, as two devices creating it at once would.
    @discardableResult
    public func addDuplicate(_ folderID: String, _ name: String, _ content: String) -> DriveFile {
        put(folderID, name, Array(content.utf8))
    }

    /// Moves anything to the bin, as the owner might in Drive.
    public func bin(_ id: String) {
        _ = try? change(id) { $0.file.trashed = true }
    }

    /// Creates the folder a test starts with, without recording a call.
    public func makeFolder(_ name: String = "Sonic") -> String {
        put(nil, name, nil).id
    }

    // MARK: Storage

    private func entry(_ id: String) throws -> Entry {
        guard let entry = state.withLock({ $0.entries.first { $0.file.id == id } }) else {
            throw DriveError.notFound("no file \(id)")
        }
        return entry
    }

    @discardableResult
    private func change(_ id: String, _ body: (inout Entry) -> Void) throws -> DriveFile {
        try state.withLock { state in
            guard let index = state.entries.firstIndex(where: { $0.file.id == id }) else {
                throw DriveError.notFound("no file \(id)")
            }
            body(&state.entries[index])
            return state.entries[index].file
        }
    }

    private func put(_ parent: String?, _ name: String, _ content: [UInt8]?) -> DriveFile {
        state.withLock { state in
            // Distinct, increasing times, so "oldest first" is well defined.
            let created = Instant(year: 2026, month: 1, day: 1)!.adding(milliseconds: state.tick * 1000)
            let file = DriveFile(
                id: "f\(state.nextID)", name: name, md5: content.map(Self.md5), createdTime: created)
            state.nextID += 1
            state.tick += 1
            state.entries.append(Entry(file: file, parent: parent, content: content))
            return file
        }
    }

    private func record(_ call: String) async throws {
        let action = state.withLock { state in
            state.calls.append(call)
            return state.before.removeValue(forKey: call)
        }
        try await action?()
        let failure = state.withLock { state in
            defer { state.failNext = nil }
            return state.failNext
        }
        if let failure { throw failure }
    }

    private static func oldestFirst(_ entries: [Entry]) -> [DriveFile] {
        entries.map(\.file).sorted { ($0.createdTime!, $0.id) < ($1.createdTime!, $1.id) }
    }

    public static func md5(_ content: [UInt8]) -> String {
        Insecure.MD5.hash(data: content).map { String(format: "%02x", $0) }.joined()
    }
}
