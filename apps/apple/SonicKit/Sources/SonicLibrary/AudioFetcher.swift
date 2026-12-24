import Foundation
import SonicModel
import UniformTypeIdentifiers

/// Fetches an episode's audio into a file for something that cannot work on a stream:
/// cutting a clip, or listening to the whole of it. It is no download of the owner's.
package struct AudioFetcher: Sendable {
    /// The server did not give the audio.
    package struct NoAudio: Error {}

    private let session: URLSession

    package init(session: URLSession) {
        self.session = session
    }

    /// A session with Sonic's name on its requests.
    package static func session(_ configuration: URLSessionConfiguration = .ephemeral) -> URLSession {
        configuration.httpAdditionalHeaders = ["User-Agent": UserAgent.sonic]
        return URLSession(configuration: configuration)
    }

    /// `onProgress` hears how much has come, from 0 to 1.
    package func fetch(
        _ address: URL, into folder: URL, onProgress: @escaping @Sendable (Double) -> Void
    ) async throws -> URL {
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
            throw NoAudio()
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
        onProgress(1)
        return file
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
