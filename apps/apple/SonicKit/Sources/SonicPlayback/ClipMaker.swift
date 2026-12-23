import AVFoundation
import Foundation
import SonicLibrary
import SonicModel
import UniformTypeIdentifiers

/// Cuts a stretch out of an episode, into an M4A file other apps can play: the sound as
/// published, at its own speed and without voice boost.
///
/// AVFoundation only cuts files, not streams (the phone's Media3 does both), so an
/// episode that is not downloaded is fetched first, into the caches. It is kept until
/// `forget`, as people move a clip's ends and cut again.
public actor ClipMaker {
    public enum Failure: Error, Equatable {
        /// The server did not give the audio.
        case noAudio
        /// The audio is there, and cannot be cut.
        case notCut
    }

    private let folder: URL
    private let session: URLSession
    private var fetched: (address: URL, file: URL)?

    /// `configuration` is for tests; the defaults suit the app.
    public init(
        folder: URL = .cachesDirectory.appending(path: "Clips"),
        configuration: URLSessionConfiguration = .ephemeral
    ) {
        configuration.httpAdditionalHeaders = ["User-Agent": UserAgent.sonic]
        self.folder = folder
        session = URLSession(configuration: configuration)
    }

    /// `clip` of `episode`, called what the rules say. `onProgress` hears how much of the
    /// episode has been fetched, from 0 to 1, when it has to be. The file is kept for a
    /// day: the app it is shared with may take its time to read it.
    public func make(
        _ clip: Clip, of episode: PlayableEpisode, onProgress: @escaping @Sendable (Double) -> Void = { _ in }
    ) async throws -> URL {
        removeOld()
        let audio =
            episode.audioURL.isFileURL
            ? episode.audioURL : try await fetch(episode.audioURL, onProgress: onProgress)
        // A folder for each, so the name is the clip's own, and one that is still being read is not replaced.
        let own = folder.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: own, withIntermediateDirectories: true)
        let file = own.appending(path: clip.fileName(title: episode.title))
        do {
            try await Self.cut(clip, from: audio, to: file, title: episode.title, show: episode.showTitle)
        } catch {
            try? FileManager.default.removeItem(at: own)
            if !(error is CancellationError) {
                SonicLog.player.warning("the clip could not be cut: \(String(describing: error), privacy: .public)")
            }
            throw Task.isCancelled ? CancellationError() : Failure.notCut
        }
        return file
    }

    /// Lets the fetched episode go: nobody is cutting any more.
    public func forget() {
        if let file = fetched?.file { try? FileManager.default.removeItem(at: file) }
        fetched = nil
    }

    private static func cut(_ clip: Clip, from audio: URL, to file: URL, title: String?, show: String?) async throws {
        // Without this, places in a file of varying bit rate are guesses.
        let asset = AVURLAsset(url: audio, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        guard let export = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetAppleM4A) else {
            throw Failure.notCut
        }
        export.timeRange = CMTimeRange(
            start: CMTime(value: clip.startSec, timescale: 1), end: CMTime(value: clip.endSec, timescale: 1))
        export.metadata = [(AVMetadataIdentifier.commonIdentifierTitle, title), (.commonIdentifierArtist, show)]
            .compactMap { identifier, text in
                guard let text else { return nil }
                let item = AVMutableMetadataItem()
                item.identifier = identifier
                item.value = text as NSString
                item.extendedLanguageTag = "und"
                return item
            }
        try await export.export(to: file, as: .m4a)
    }

    private func fetch(_ address: URL, onProgress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        if let fetched, fetched.address == address, FileManager.default.fileExists(atPath: fetched.file.path) {
            return fetched.file
        }
        forget()
        onProgress(0)
        let watch = ProgressWatch()
        let reporting = Task {
            while !Task.isCancelled {
                try await Task.sleep(for: .milliseconds(200))
                if let fraction = watch.fraction { onProgress(fraction) }
            }
        }
        defer { reporting.cancel() }
        let (temporary, response) = try await session.download(from: address, delegate: watch)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
            http.mimeType != "text/html"  // a paywall or an error page
        else {
            try? FileManager.default.removeItem(at: temporary)
            throw Failure.noAudio
        }
        // AVFoundation goes by the name.
        let known = ["mp3", "m4a", "mp4", "aac"]
        let own = address.pathExtension.lowercased()
        let type =
            known.contains(own)
            ? own : http.mimeType.flatMap { UTType(mimeType: $0)?.preferredFilenameExtension } ?? "mp3"
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appending(path: "episode-\(UUID().uuidString).\(type)")
        try FileManager.default.moveItem(at: temporary, to: file)
        fetched = (address, file)
        onProgress(1)
        return file
    }

    private func removeOld() {
        let files = FileManager.default
        let dayAgo = Date.now.addingTimeInterval(-24 * 3600)
        let all = (try? files.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.creationDateKey])) ?? []
        for one in all where one != fetched?.file {
            let made = (try? one.resourceValues(forKeys: [.creationDateKey]))?.creationDate
            if let made, made < dayAgo { try? files.removeItem(at: one) }
        }
    }
}

/// How far a download is. The async `download` tells its delegate nothing but the task.
private final class ProgressWatch: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var task: URLSessionTask?

    /// Nil while the size is not known.
    var fraction: Double? {
        let progress = lock.withLock { task?.progress }
        guard let progress, !progress.isIndeterminate else { return nil }
        return progress.fractionCompleted
    }

    func urlSession(_ session: URLSession, didCreateTask task: URLSessionTask) {
        lock.withLock { self.task = task }
    }
}
