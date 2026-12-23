import CryptoKit
import Foundation
import SonicModel
import SwiftData

// Download records: the phone's `DownloadRepository` (`:core:data`). The
// transfers themselves are `Downloader`'s; this side decides what is kept,
// names the files, and finds what automatic downloads and the played-episode
// clean-up should touch.

/// What to download automatically after a check: a show's own choice
/// (`Show.autoDownload`), else the one in Settings. The phone's values.
public enum AutoDownload: String, Sendable, CaseIterable, Identifiable {
    case off
    /// The newest new episode of each check.
    case latest
    /// Every new episode.
    case all

    public var id: Self { self }
}

/// One episode to fetch: where from, and the file it becomes.
public struct DownloadJob: Sendable, Equatable {
    public let ref: EpisodeRef
    public let url: URL
    public let fileName: String
}

/// Download records, and the rules over them.
public enum DownloadRules {
    /// Only episodes published within this many days count as new for automatic
    /// downloads (a feed that re-keys its archive must not fill the disk).
    public static let newWithinDays: Int64 = 7

    /// The file a download is kept in: `<show id>-<24 hex digits of SHA-256 of
    /// the episode key>.<extension>`, the extension the address's (lower-cased,
    /// one to five letters or digits), else `audio`. The phone names files
    /// the same way.
    public static func fileName(for ref: EpisodeRef, url: String) -> String {
        let digest = SHA256.hash(data: Data(ref.guid.utf8))
        let hash = digest.prefix(12).map { String(format: "%02x", $0) }.joined()
        let path = url.split(separator: "?", maxSplits: 1).first.map(String.init) ?? url
        let last =
            (path.split(separator: "#", maxSplits: 1).first.map(String.init) ?? path)
            .split(separator: "/").last.map(String.init) ?? ""
        var ext = "audio"
        if let dot = last.lastIndex(of: "."), last.index(after: dot) < last.endIndex {
            let candidate = last[last.index(after: dot)...].lowercased()
            if (1...5).contains(candidate.count),
                candidate.unicodeScalars.allSatisfy({ ("a"..."z").contains($0) || ("0"..."9").contains($0) })
            {
                ext = candidate
            }
        }
        return "\(ref.showID)-\(hash).\(ext)"
    }
}

// MARK: - The store's side

extension LibraryStore {
    /// Records that an episode should be downloaded. A finished download stays
    /// as it is (nil); a failed or unfinished one starts over. Nil too when the
    /// episode has no audio address.
    func requestDownload(showID: String, guid: String, automatic: Bool, now: Int64) throws -> DownloadJob? {
        let ref = EpisodeRef(showID: showID, guid: guid)
        if let existing = try download(showID, guid) {
            guard existing.state != DownloadState.done.rawValue, let url = URL(toFetch: existing.url) else {
                return nil
            }
            try saving {
                existing.state = DownloadState.queued.rawValue
                existing.error = nil
                existing.bytesDone = 0
            }
            return DownloadJob(ref: ref, url: url, fileName: existing.fileName)
        }
        // An episode of a show not followed downloads from its cached address.
        let known = try episode(showID, guid)?.enclosureURL ?? cachedDetails(of: ref)?.enclosureURL
        guard let address = known, let url = URL(toFetch: address) else { return nil }
        let fileName = DownloadRules.fileName(for: ref, url: address)
        try saving {
            modelContext.insert(
                Download(
                    showID: showID, episodeGuid: guid, url: address, fileName: fileName,
                    state: DownloadState.queued.rawValue, requestedAt: now, automatic: automatic))
        }
        return DownloadJob(ref: ref, url: url, fileName: fileName)
    }

    func setDownloadState(showID: String, guid: String, _ state: DownloadState, error: String? = nil) throws {
        guard let row = try download(showID, guid) else { return }
        try saving {
            row.state = state.rawValue
            row.error = error
        }
    }

    func finishDownload(showID: String, guid: String, bytes: Int64, now: Int64) throws {
        guard let row = try download(showID, guid) else { return }
        try saving {
            row.state = DownloadState.done.rawValue
            row.bytesDone = bytes
            row.bytesTotal = bytes
            row.finishedAt = now
            row.error = nil
        }
    }

    /// Deletes the record; returns its file's name, for the caller to delete.
    func deleteDownload(showID: String, guid: String) throws -> String? {
        guard let row = try download(showID, guid) else { return nil }
        let name = row.fileName
        try saving { modelContext.delete(row) }
        return name
    }

    /// Downloads in the given states, oldest request first.
    func downloadJobs(in states: [DownloadState]) throws -> [DownloadJob] {
        let wanted = Set(states.map(\.rawValue))
        return try modelContext.fetch(FetchDescriptor<Download>(sortBy: [SortDescriptor(\.requestedAt)]))
            .filter { wanted.contains($0.state) }
            .compactMap { row in
                URL(toFetch: row.url).map {
                    DownloadJob(
                        ref: EpisodeRef(showID: row.showID, guid: row.episodeGuid), url: $0, fileName: row.fileName)
                }
            }
    }

    /// Finished downloads whose episode was played after they were asked for.
    /// One downloaded to hear again after playing it is kept (the phone's rule).
    func playedDownloads() throws -> [EpisodeRef] {
        let done = DownloadState.done.rawValue
        let rows = try modelContext.fetch(FetchDescriptor<Download>(predicate: #Predicate { $0.state == done }))
        return try rows.compactMap { row in
            guard let progress = try progress(row.showID, row.episodeGuid), progress.played,
                progress.changedAt > row.requestedAt
            else { return nil }
            return EpisodeRef(showID: row.showID, guid: row.episodeGuid)
        }
    }

    /// Every record's file name, and the records marked finished.
    func downloadFiles() throws -> (all: Set<String>, done: [(EpisodeRef, String)]) {
        let rows = try modelContext.fetch(FetchDescriptor<Download>())
        return (
            Set(rows.map(\.fileName)),
            rows.filter { $0.state == DownloadState.done.rawValue }.map {
                (EpisodeRef(showID: $0.showID, guid: $0.episodeGuid), $0.fileName)
            }
        )
    }

    /// The new episodes a check found that automatic downloads should fetch:
    /// per show, its own choice or `fallback`; only episodes published within
    /// `DownloadRules.newWithinDays` (or undated); `latest` takes the newest.
    func automaticPicks(_ results: [RefreshResult], fallback: AutoDownload, now: Instant) throws -> [EpisodeRef] {
        let since = now.adding(days: -DownloadRules.newWithinDays).millisecondsSinceEpoch
        var picks: [EpisodeRef] = []
        for result in results where result.error == nil && !result.newGuids.isEmpty {
            guard let show = try show(result.showID) else { continue }
            let choice = show.autoDownload.flatMap(AutoDownload.init(rawValue:)) ?? fallback
            guard choice != .off else { continue }
            let recent = try result.newGuids.filter { guid in
                guard let episode = try episode(result.showID, guid), episode.enclosureURL != nil else { return false }
                return episode.publishedAt.map { $0 >= since } ?? true
            }
            let chosen = choice == .latest ? Array(recent.prefix(1)) : recent
            picks += chosen.map { EpisodeRef(showID: result.showID, guid: $0) }
        }
        return picks
    }
}

// MARK: - The library's side

extension Library {
    /// Records a download request; nil when there is nothing to fetch (already
    /// downloaded, or no audio).
    public func requestDownload(_ ref: EpisodeRef, automatic: Bool = false) async -> DownloadJob? {
        try? await store.requestDownload(
            showID: ref.showID, guid: ref.guid, automatic: automatic, now: clock.now().millisecondsSinceEpoch)
    }

    public func downloadStarted(_ ref: EpisodeRef) async {
        try? await store.setDownloadState(showID: ref.showID, guid: ref.guid, .downloading)
    }

    public func downloadFinished(_ ref: EpisodeRef, bytes: Int64) async {
        try? await store.finishDownload(
            showID: ref.showID, guid: ref.guid, bytes: bytes, now: clock.now().millisecondsSinceEpoch)
    }

    public func downloadFailed(_ ref: EpisodeRef, reason: String) async {
        try? await store.setDownloadState(showID: ref.showID, guid: ref.guid, .failed, error: reason)
    }

    /// Removes a download: its record and its file.
    public func removeDownload(_ ref: EpisodeRef) async {
        guard let name = try? await store.deleteDownload(showID: ref.showID, guid: ref.guid) else { return }
        if let file = downloadFolder?.existingFile(named: name) { try? FileManager.default.removeItem(at: file) }
    }

    /// Downloads asked for and not finished (after a restart, they go on).
    public func unfinishedDownloads() async -> [DownloadJob] {
        (try? await store.downloadJobs(in: [.queued, .downloading])) ?? []
    }

    /// Removes every finished download whose episode has been played since.
    /// Returns how many went.
    @discardableResult
    public func removePlayedDownloads() async -> Int {
        let played = (try? await store.playedDownloads()) ?? []
        for ref in played { await removeDownload(ref) }
        if !played.isEmpty { SonicLog.downloads.info("removed \(played.count) played downloads") }
        return played.count
    }

    /// Brings records and files back in step: a finished record whose file is
    /// gone is dropped, and a file no record names is deleted.
    public func reconcileDownloads() async {
        guard let folder = downloadFolder, let files = try? await store.downloadFiles() else { return }
        for (ref, name) in files.done where folder.existingFile(named: name) == nil {
            _ = try? await store.deleteDownload(showID: ref.showID, guid: ref.guid)
            SonicLog.downloads.info("the file of \(ref.description, privacy: .public) is gone; record dropped")
        }
        let present =
            (try? FileManager.default.contentsOfDirectory(atPath: folder.url.path(percentEncoded: false))) ?? []
        for name in present where !files.all.contains(name) {
            try? FileManager.default.removeItem(at: folder.file(named: name))
        }
    }

    /// The episodes automatic downloads should fetch after a check.
    public func automaticDownloads(after results: [RefreshResult], fallback: AutoDownload) async -> [EpisodeRef] {
        (try? await store.automaticPicks(results, fallback: fallback, now: clock.now())) ?? []
    }
}
