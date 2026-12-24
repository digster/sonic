import Foundation
import SonicDrive
import SonicModel
import SonicSync

/// Something about one Drive file that sync cannot settle alone. Other files sync regardless.
public enum SyncIssue: Sendable, Hashable, Codable {
    /// Written by a newer Sonic: neither applied nor overwritten until this app is updated.
    case newer(file: String)
    /// Not a file this app can read; replaced by this Mac's copy only if the owner agrees.
    case unreadable(file: String, reason: String)
    /// Drive's list would leave this Mac following none of its shows.
    case emptyLibrary(showsHere: Int)
    /// This Mac's own copy failed the contract's checks: a bug, so it is not uploaded.
    case cannotWrite(file: String, reason: String)
}

/// The owner's answer to a `SyncIssue`, given to the next sync.
public enum SyncApproval: Sendable, Hashable {
    /// Replace an unreadable Drive file with this Mac's copy.
    case replaceUnreadable(file: String)
    /// Apply a list that unfollows every show here.
    case emptyLibrary
}

/// Records by kind: what a merge adds to one side.
public struct SyncCounts: Sendable, Equatable {
    public var shows = 0
    public var savedEpisodes = 0
    public var playlists = 0
    public var progress = 0
    public var historyEntries = 0
    public var bookmarks = 0

    public init(
        shows: Int = 0, savedEpisodes: Int = 0, playlists: Int = 0, progress: Int = 0, historyEntries: Int = 0,
        bookmarks: Int = 0
    ) {
        self.shows = shows
        self.savedEpisodes = savedEpisodes
        self.playlists = playlists
        self.progress = progress
        self.historyEntries = historyEntries
        self.bookmarks = bookmarks
    }

    public var total: Int { shows + savedEpisodes + playlists + progress + historyEntries + bookmarks }

    mutating func add(_ count: Int, of kind: Kind) {
        switch kind {
        case .subscriptions: shows += count
        case .saved: savedEpisodes += count
        case .playlists: playlists += count
        case .progress: progress += count
        case .bookmarks: bookmarks += count
        case .history: historyEntries += count
        // Made from the audio, and made again when they are lost: nothing to ask the owner about.
        case .digests, .transcripts: break
        }
    }
}

/// What a sync did, or in a preview would do.
public struct SyncReport: Sendable, Equatable {
    public var issues: [SyncIssue] = []
    /// Shows to read from their feeds: new on this Mac, or moved.
    public var toRefresh: [String] = []
    /// Files written to Drive.
    public var uploaded: [String] = []
    /// What the merge brought to this Mac, and what it sent.
    public var addedHere = SyncCounts()
    public var addedToDrive = SyncCounts()
    /// Whether each side held any records before the merge: the first connect asks only when both did.
    public var deviceHadData = false
    public var driveHadData = false
    /// Keys left for the next sync because they changed here meanwhile.
    public var deferred = 0

    public init() {}
}

/// The Sonic folder was deleted or put in the bin: sync stops until Drive is connected again.
public struct SyncFolderGone: Error, Sendable {}

/// One sync with the Drive folder: download, merge, apply, upload, per file
/// (plan, "How sync works"; schema/README.md, "Merging"). The phone's
/// `DriveSync` (`:core:data`).
///
/// For each file: Drive's copy is read (or taken from the cache when its
/// checksum has not moved) and checked; a newer or unreadable copy is left alone
/// and reported. Duplicates that two devices created at once are merged in and
/// put in the bin. The merged result is applied to the library and, when it
/// differs from Drive's, uploaded. Every step can be repeated: a sync cut short
/// just runs again.
///
/// Runs must not overlap; `SyncCoordinator` sees to it.
public struct DriveSync: Sendable {
    private let store: LibraryStore
    private let drive: any DriveAPI
    private let cache: SyncCache
    private let clock: any ChangeClock
    /// `generatedBy` in written files, e.g. `sonic-mac/0.1.0`.
    private let generatedBy: String

    public init(
        library: Library, drive: any DriveAPI, cache: SyncCache, clock: any ChangeClock, generatedBy: String
    ) {
        store = library.store
        self.drive = drive
        self.cache = cache
        self.clock = clock
        self.generatedBy = generatedBy
    }

    /// The Drive file name for a kind: `subscriptions.json`, `history-2026.json`.
    static func fileName(_ kind: Kind, year: Int?) -> String {
        year.map { "history-\($0).json" } ?? "\(kind.wireName).json"
    }

    /// What a first connect would do, changing nothing on either side.
    public func preview(folderID: String) async throws -> SyncReport {
        try await run(folderID, mode: .firstConnect, approvals: [], commit: false)
    }

    public func sync(
        folderID: String, mode: MergeMode, approvals: Set<SyncApproval> = []
    ) async throws -> SyncReport {
        try await run(folderID, mode: mode, approvals: approvals, commit: true)
    }

    // MARK: - One run

    /// One Drive file: a keyed kind, or one year of history.
    private struct Target {
        let kind: Kind
        var year: Int?

        var name: String { DriveSync.fileName(kind, year: year) }
    }

    private struct Run {
        let folderID: String
        let mode: MergeMode
        let approvals: Set<SyncApproval>
        let commit: Bool
        var report = SyncReport()
        /// The Drive ids of the files written.
        var written: Set<String> = []
    }

    private func run(
        _ folderID: String, mode: MergeMode, approvals: Set<SyncApproval>, commit: Bool
    ) async throws -> SyncReport {
        do {
            guard try await !drive.file(folderID).trashed else { throw SyncFolderGone() }
        } catch DriveError.notFound {
            throw SyncFolderGone()
        }
        let listed = Dictionary(grouping: try await drive.files(in: folderID), by: \.name)
        let years = try await store.syncHistoryYears().union(listed.keys.compactMap(Self.historyYear))
        let targets =
            Kind.merged.map { Target(kind: $0) }
            + years.sorted().map { Target(kind: .history, year: $0) }

        var run = Run(folderID: folderID, mode: mode, approvals: approvals, commit: commit)
        // Before the digests that name them, so that no device looks for one in vain.
        if commit { try await sendTranscripts(listed, &run) }
        for target in targets {
            try Task.checkCancellation()
            try await sync(target, files: listed[target.name] ?? [], in: &run)
        }
        // Only now: a merge may have brought back what an old marker here says is removed.
        if commit { try await binTranscripts(listed) }
        if commit { await cache.retain(run.written.union(listed.values.joined().map(\.id))) }
        let report = run.report
        SonicLog.sync.info(
            "sync (\(mode.rawValue, privacy: .public)\(commit ? "" : ", preview", privacy: .public)): \(report.uploaded.count) uploaded, \(report.addedHere.total) here, \(report.addedToDrive.total) to Drive, \(report.issues.count) issues"
        )
        return report
    }

    /// Sends the transcripts made on this Mac that Drive has not got as they are now. They
    /// are no part of the merges: each is made on one device, and read whole on the others.
    private func sendTranscripts(_ listed: [String: [DriveFile]], _ run: inout Run) async throws {
        for made in try await store.madeTranscripts() {
            let name = DigestFiles.transcriptName(of: made.ref)
            let version = String(made.changedAt)
            if listed[name] != nil, await cache.sentVersion(of: name) == version { continue }
            try Task.checkCancellation()
            guard let paragraphs = try await store.madeParagraphs(of: made.ref) else { continue }
            let bytes = DigestFiles.transcript(
                paragraphs, of: made.ref, audioMs: made.audioMs, changedAt: made.changedAt, generatedBy: generatedBy)
            let checked = Validator.validate(.transcripts, bytes: bytes)
            guard checked.outcome == .valid else {
                SonicLog.sync.error(
                    "refusing to upload a transcript, it fails the contract: \(checked.errors.prefix(3), privacy: .public)"
                )
                continue
            }
            let file =
                if let known = listed[name]?.first {
                    try await drive.update(known.id, content: bytes)
                } else {
                    try await drive.create(in: run.folderID, name: name, content: bytes)
                }
            try await cache.setSentVersion(version, of: name)
            run.written.insert(file.id)
            run.report.uploaded.append(name)
        }
    }

    /// Puts the transcripts of removed digests in the bin.
    private func binTranscripts(_ listed: [String: [DriveFile]]) async throws {
        for ref in try await store.removedDigests() {
            for file in listed[DigestFiles.transcriptName(of: ref)] ?? [] { try await drive.trash(file.id) }
        }
    }

    /// An episode's transcript that another device made; nil when Drive has none.
    func fetchTranscript(of ref: EpisodeRef, folderID: String) async throws -> [TranscriptParagraph]? {
        let name = DigestFiles.transcriptName(of: ref)
        guard let file = try await drive.files(in: folderID).first(where: { $0.name.exactlyEquals(name) }) else {
            return nil
        }
        return DigestFiles.paragraphs(try await drive.download(file.id), of: ref)
    }

    /// The year of a history file this app could have written; nil for any other name.
    private static func historyYear(_ name: String) -> Int? {
        guard Kind.of(fileName: name) == .history,
            let year = Int(name.dropFirst("history-".count).dropLast(".json".count)),
            LibraryStore.historyYears.contains(year), fileName(.history, year: year).exactlyEquals(name)
        else { return nil }
        return year
    }

    private func sync(_ target: Target, files: [DriveFile], in run: inout Run) async throws {
        guard case .usable(let remote) = try await readDrive(target, files, &run) else { return }

        let snapshot = try await store.syncSnapshot(
            target.kind, year: target.year, topLevel: await cache.topLevel(of: target.name))
        let merge = Merge.merge(
            target.kind, local: snapshot.document, remote: remote, now: clock.now(), mode: run.mode)
        if merge.guardRequired == .confirmEmptyLibrary, !run.approvals.contains(.emptyLibrary) {
            SonicLog.sync.warning("Drive's list would unfollow every show here; waiting for the owner")
            run.report.issues.append(.emptyLibrary(showsHere: snapshot.recordKeys.count))
            return
        }

        let mergedKeys = Self.recordKeys(target.kind, merge.document)
        let remoteKeys = remote.map { Self.recordKeys(target.kind, $0) } ?? []
        run.report.addedHere.add(mergedKeys.subtracting(snapshot.recordKeys).count, of: target.kind)
        run.report.addedToDrive.add(mergedKeys.subtracting(remoteKeys).count, of: target.kind)
        if !snapshot.recordKeys.isEmpty { run.report.deviceHadData = true }
        if !remoteKeys.isEmpty { run.report.driveHadData = true }
        guard run.commit else { return }

        try await cache.setTopLevel(merge.document.without(Array(target.kind.knownTopLevel)), of: target.name)
        let isUnchangedHere =
            SyncRecords.text(merge.document)
            == SyncRecords.text(Normalise.document(target.kind, snapshot.document))
        if !isUnchangedHere {
            let applied = try await store.applySync(merge.document, over: snapshot)
            run.report.toRefresh += applied.toRefresh
            run.report.deferred += applied.skipped
        }

        // An unreadable copy the owner agreed to replace, or duplicates folded in, always need writing.
        guard merge.uploadNeeded || files.count > 1 || (!files.isEmpty && remote == nil) else { return }
        try await upload(merge.document, target, over: files, &run)
    }

    private enum DriveCopy {
        /// Every readable copy folded into one document; nil when Drive has none to use.
        case usable(JSONObject?)
        /// Left alone and reported.
        case leftAlone
    }

    /// Drive's copies of one file, checked as schema/README.md, "Reading a file", says.
    private func readDrive(_ target: Target, _ files: [DriveFile], _ run: inout Run) async throws -> DriveCopy {
        var remote: JSONObject?
        for file in files {
            let bytes: [UInt8]
            if let cached = await cache.content(of: file.id, md5: file.md5) {
                bytes = cached
            } else {
                bytes = try await drive.download(file.id)
                try await cache.store(bytes, for: file.id, md5: file.md5)
            }
            let checked = Validator.validate(target.kind, bytes: bytes, fileYear: target.year)
            switch (checked.outcome, checked.document) {
            case (.newer, _):
                SonicLog.sync.warning("\(target.name, privacy: .public) was written by a newer Sonic; left alone")
                run.report.issues.append(.newer(file: target.name))
                return .leftAlone
            case (.valid, let document?):
                // Two devices that created the file at once: fold every copy in.
                remote =
                    remote.map {
                        Merge.merge(target.kind, local: document, remote: $0, now: clock.now()).document
                    } ?? document
            default:
                let reason = checked.errors.first ?? "unreadable"
                SonicLog.sync.warning(
                    "\(target.name, privacy: .public) on Drive is unreadable: \(reason, privacy: .public)")
                guard run.approvals.contains(.replaceUnreadable(file: target.name)) else {
                    run.report.issues.append(.unreadable(file: target.name, reason: reason))
                    return .leftAlone
                }
            // The owner agreed: this copy is ignored, and overwritten by the upload.
            }
        }
        return .usable(remote)
    }

    /// Writes the merged document to Drive with this app's header, canonical and
    /// checked, over the oldest copy; other copies go to the bin.
    private func upload(
        _ document: JSONObject, _ target: Target, over files: [DriveFile], _ run: inout Run
    ) async throws {
        let withHeader = document.with("updatedAt", .string(clock.now().canonical))
            .with("generatedBy", .string(generatedBy))
        let bytes = Array(Normalise.write(target.kind, withHeader).utf8)
        let checked = Validator.validate(target.kind, bytes: bytes, fileYear: target.year)
        guard checked.outcome == .valid else {
            SonicLog.sync.error(
                "refusing to upload \(target.name, privacy: .public), it fails the contract: \(checked.errors.prefix(3), privacy: .public)"
            )
            run.report.issues.append(.cannotWrite(file: target.name, reason: checked.errors.first ?? "invalid"))
            return
        }
        let file =
            if let primary = files.first {
                try await drive.update(primary.id, content: bytes)
            } else {
                try await drive.create(in: run.folderID, name: target.name, content: bytes)
            }
        try await cache.store(bytes, for: file.id, md5: file.md5)
        run.written.insert(file.id)
        // Their records are in the copy just written; the bin keeps them should anything be amiss.
        for duplicate in files.dropFirst() {
            SonicLog.sync.info(
                "\(target.name, privacy: .public): putting a duplicate (\(duplicate.id, privacy: .public)) in the bin")
            try await drive.trash(duplicate.id)
        }
        run.report.uploaded.append(target.name)
    }

    private static func recordKeys(_ kind: Kind, _ document: JSONObject) -> Set<RecordKey> {
        Set((document.array(kind.records) ?? []).compactMap(\.objectValue).compactMap(kind.key))
    }
}
