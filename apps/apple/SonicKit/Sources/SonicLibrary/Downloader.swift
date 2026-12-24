import Foundation
import Observation
import SonicModel
import Synchronization

/// Downloads on this Mac: never synced (each device chooses what to keep).
/// The phone's choices, less Wi-Fi only (a Mac rarely pays by the byte).
@MainActor
@Observable
public final class DownloadSettings {
    /// Remove a download once its episode has been played (on by default).
    public private(set) var removePlayed: Bool
    /// What to download after a check, for shows without a choice of their own (off by default).
    public private(set) var automatic: AutoDownload

    private let defaults: UserDefaults

    private enum Key {
        static let removePlayed = "downloads.removePlayed"
        static let automatic = "downloads.automatic"
    }

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        removePlayed = defaults.object(forKey: Key.removePlayed) as? Bool ?? true
        automatic = AutoDownload(rawValue: defaults.string(forKey: Key.automatic) ?? "") ?? .off
    }

    public func setRemovePlayed(_ value: Bool) {
        removePlayed = value
        defaults.set(value, forKey: Key.removePlayed)
    }

    public func setAutomatic(_ value: AutoDownload) {
        automatic = value
        defaults.set(value.rawValue, forKey: Key.automatic)
    }
}

/// How far a download has come, for the screens.
public struct DownloadProgress: Sendable, Equatable {
    public var bytesDone: Int64
    public var bytesTotal: Int64?
    /// From 0 to 1, when the size is known.
    public var fraction: Double? {
        guard let bytesTotal, bytesTotal > 0 else { return nil }
        return min(1, Double(bytesDone) / Double(bytesTotal))
    }
}

/// Fetches episodes to the download folder: the phone's `Downloads` and
/// `EpisodeDownloader` in one.
///
/// - Two transfers at a time; the rest wait in order.
/// - `URLSession` download tasks with Sonic's user agent. A transfer that
///   fails on the network is tried again (three times in all, a little later
///   each time), from where it stopped when the server allows (resume data).
/// - A page instead of audio (`text/html`, say a paywall or an error page) or
///   an error status fails at once.
/// - The file is moved into place only once complete, so a file in the folder
///   is always whole; the record says done after that.
/// - `progress` is what screens show; it is kept in memory and changes at
///   most once per percent.
@MainActor
@Observable
public final class Downloader {
    /// Runs when an episode has been downloaded.
    @ObservationIgnored public var onDownloaded: (@MainActor (EpisodeRef) -> Void)?
    /// Downloads running or waiting, and how far each has come.
    public private(set) var progress: [EpisodeRef: DownloadProgress] = [:]
    public let settings: DownloadSettings

    /// Transfers at once.
    public static let parallel = 2
    /// Tries per transfer.
    public static let attempts = 3

    @ObservationIgnored private let library: Library
    @ObservationIgnored private let folder: DownloadFolder
    @ObservationIgnored private let session: URLSession
    @ObservationIgnored private let delegate: DownloadDelegate
    @ObservationIgnored private var waiting: [DownloadJob] = []
    @ObservationIgnored private var running: [EpisodeRef: Task<Void, Never>] = [:]
    @ObservationIgnored private var tasks: [EpisodeRef: URLSessionDownloadTask] = [:]
    /// Wait before a retry, by attempt; tests make it nothing.
    @ObservationIgnored private let retryDelay: @Sendable (Int) -> Duration

    public init(
        library: Library, folder: DownloadFolder, settings: DownloadSettings,
        configuration: URLSessionConfiguration = .default,
        retryDelay: @escaping @Sendable (Int) -> Duration = { .seconds(5 * $0) }
    ) {
        self.library = library
        self.folder = folder
        self.settings = settings
        self.retryDelay = retryDelay
        let delegate = DownloadDelegate()
        self.delegate = delegate
        configuration.httpAdditionalHeaders = ["User-Agent": UserAgent.sonic]
        configuration.httpShouldSetCookies = false
        configuration.httpCookieStorage = nil
        configuration.urlCache = nil
        session = URLSession(configuration: configuration, delegate: delegate, delegateQueue: nil)
    }

    // MARK: - Asking

    /// Downloads an episode (again, if it failed); nothing if it is downloaded or on its way.
    public func download(_ ref: EpisodeRef, automatic: Bool = false) async {
        guard progress[ref] == nil else { return }
        progress[ref] = DownloadProgress(bytesDone: 0)
        guard let job = await library.requestDownload(ref, automatic: automatic) else {
            progress[ref] = nil
            return
        }
        enqueue(job)
    }

    /// Stops a download that is running or waiting, and forgets it.
    public func cancel(_ ref: EpisodeRef) async {
        waiting.removeAll { $0.ref == ref }
        tasks[ref]?.cancel()
        running[ref]?.cancel()
        progress[ref] = nil
        await library.removeDownload(ref)
    }

    /// Removes a finished download (or stops one under way).
    public func remove(_ ref: EpisodeRef) async {
        if progress[ref] != nil {
            await cancel(ref)
        } else {
            await library.removeDownload(ref)
        }
    }

    /// As Sonic opens: records and files back in step, unfinished downloads
    /// go on, and played ones go when that setting is on.
    public func start() async {
        try? folder.create()
        await library.reconcileDownloads()
        for job in await library.unfinishedDownloads() where progress[job.ref] == nil {
            progress[job.ref] = DownloadProgress(bytesDone: 0)
            enqueue(job)
        }
        if settings.removePlayed { await library.removePlayedDownloads() }
    }

    /// After a check: the new episodes automatic downloads should fetch.
    public func afterRefresh(_ results: [RefreshResult]) async {
        let picks = await library.automaticDownloads(after: results, fallback: settings.automatic)
        for ref in picks { await download(ref, automatic: true) }
        if !picks.isEmpty { SonicLog.downloads.info("automatic downloads: \(picks.count) new episodes") }
    }

    /// An episode played to its end: its download goes when that setting is on.
    public func episodeFinished(_ ref: EpisodeRef) async {
        guard settings.removePlayed else { return }
        await library.removePlayedDownloads()
    }

    /// Waits until nothing runs or waits (tests).
    func idle() async {
        while let task = running.values.first {
            await task.value
        }
    }

    // MARK: - Running

    private func enqueue(_ job: DownloadJob) {
        waiting.append(job)
        pump()
    }

    private func pump() {
        while running.count < Self.parallel, !waiting.isEmpty {
            let job = waiting.removeFirst()
            running[job.ref] = Task { [weak self] in
                await self?.run(job)
                self?.running[job.ref] = nil
                self?.tasks[job.ref] = nil
                self?.pump()
            }
        }
    }

    private func run(_ job: DownloadJob) async {
        await library.downloadStarted(job.ref)
        var resumeData: Data?
        for attempt in 1...Self.attempts {
            do {
                let bytes = try await transfer(job, resumingFrom: resumeData)
                await library.downloadFinished(job.ref, bytes: bytes)
                progress[job.ref] = nil
                SonicLog.downloads.info("downloaded \(job.ref.description, privacy: .public): \(bytes) bytes")
                onDownloaded?(job.ref)
                return
            } catch let problem as DownloadProblem {
                if Task.isCancelled || problem.cancelled { return }
                resumeData = problem.resumeData
                SonicLog.downloads.warning(
                    "download of \(job.ref.description, privacy: .public) failed (try \(attempt)): \(problem.message, privacy: .public)"
                )
                guard problem.retryable, attempt < Self.attempts else {
                    await library.downloadFailed(job.ref, reason: problem.message)
                    progress[job.ref] = nil
                    return
                }
                try? await Task.sleep(for: retryDelay(attempt))
                if Task.isCancelled { return }
            } catch {
                return
            }
        }
    }

    /// One transfer: the file is in place when it returns its size.
    private func transfer(_ job: DownloadJob, resumingFrom resumeData: Data?) async throws -> Int64 {
        let destination = folder.file(named: job.fileName)
        let ref = job.ref
        let url = await library.audioRoute.best(for: job.url)
        return try await withCheckedThrowingContinuation { continuation in
            let task =
                resumeData.map { session.downloadTask(withResumeData: $0) } ?? session.downloadTask(with: url)
            delegate.register(
                task.taskIdentifier, destination: destination,
                progress: { [weak self] done, total in
                    Task { @MainActor in self?.progressed(ref, done: done, total: total) }
                }, continuation: continuation)
            tasks[ref] = task
            task.resume()
        }
    }

    private func progressed(_ ref: EpisodeRef, done: Int64, total: Int64?) {
        guard let current = progress[ref] else { return }
        let next = DownloadProgress(bytesDone: done, bytesTotal: total)
        let step = abs((next.fraction ?? 0) - (current.fraction ?? 0))
        if step >= 0.01 || current.bytesTotal != total || next.fraction == 1 { progress[ref] = next }
    }
}

/// Why a transfer did not finish, written to be shown.
struct DownloadProblem: Error {
    let message: String
    /// Worth trying again (the network), unlike a page or an error status.
    let retryable: Bool
    var resumeData: Data?
    var cancelled = false
}

/// `URLSession`'s download callbacks, handed to each transfer's continuation.
/// The session calls them on its own queue; the table is behind a mutex.
final class DownloadDelegate: NSObject, URLSessionDownloadDelegate, Sendable {
    private struct Transfer {
        let destination: URL
        let progress: @Sendable (Int64, Int64?) -> Void
        let continuation: CheckedContinuation<Int64, any Error>
        /// Set once the file is in place, or why it is not.
        var outcome: Result<Int64, DownloadProblem>?
    }

    private let transfers = Mutex<[Int: Transfer]>([:])

    func register(
        _ id: Int, destination: URL, progress: @escaping @Sendable (Int64, Int64?) -> Void,
        continuation: CheckedContinuation<Int64, any Error>
    ) {
        transfers.withLock {
            $0[id] = Transfer(destination: destination, progress: progress, continuation: continuation)
        }
    }

    func urlSession(
        _ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64
    ) {
        let progress = transfers.withLock { $0[downloadTask.taskIdentifier]?.progress }
        progress?(totalBytesWritten, totalBytesExpectedToWrite > 0 ? totalBytesExpectedToWrite : nil)
    }

    /// The file must be moved before this returns: the session deletes it after.
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard let destination = transfers.withLock({ $0[downloadTask.taskIdentifier]?.destination }) else { return }
        let outcome = Self.keep(location, at: destination, response: downloadTask.response)
        transfers.withLock { $0[downloadTask.taskIdentifier]?.outcome = outcome }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        guard let transfer = transfers.withLock({ $0.removeValue(forKey: task.taskIdentifier) }) else { return }
        if let error {
            let nsError = error as NSError
            var problem = DownloadProblem(
                message: Self.describe(error), retryable: true,
                resumeData: nsError.userInfo[NSURLSessionDownloadTaskResumeData] as? Data)
            problem.cancelled = nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled
            transfer.continuation.resume(throwing: problem)
            return
        }
        switch transfer.outcome {
        case .success(let bytes)?: transfer.continuation.resume(returning: bytes)
        case .failure(let problem)?: transfer.continuation.resume(throwing: problem)
        case nil:
            transfer.continuation.resume(throwing: DownloadProblem(message: "Nothing was downloaded.", retryable: true))
        }
    }

    /// Checks what arrived and moves it into place.
    static func keep(_ location: URL, at destination: URL, response: URLResponse?) -> Result<Int64, DownloadProblem> {
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            return .failure(DownloadProblem(message: "The server answered \(http.statusCode).", retryable: false))
        }
        if let type = response?.mimeType?.lowercased(), type.hasPrefix("text/html") {
            return .failure(DownloadProblem(message: "The server sent a web page, not audio.", retryable: false))
        }
        do {
            let manager = FileManager.default
            if manager.fileExists(atPath: destination.path(percentEncoded: false)) {
                try manager.removeItem(at: destination)
            }
            try manager.moveItem(at: location, to: destination)
            let size = try manager.attributesOfItem(atPath: destination.path(percentEncoded: false))[.size] as? Int64
            return .success(size ?? 0)
        } catch {
            return .failure(
                DownloadProblem(message: "The file could not be kept: \(error.localizedDescription)", retryable: false))
        }
    }

    private static func describe(_ error: any Error) -> String {
        guard let url = error as? URLError else { return error.localizedDescription }
        return switch url.code {
        case .notConnectedToInternet, .networkConnectionLost: "No internet connection."
        case .timedOut: "The server took too long."
        case .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed: "The server could not be reached."
        default: url.localizedDescription
        }
    }
}
