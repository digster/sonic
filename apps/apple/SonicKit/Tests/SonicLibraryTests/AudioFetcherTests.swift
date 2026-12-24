import Foundation
import SonicWebTestSupport
import Synchronization
import Testing

@testable import SonicLibrary

/// What a fetch tells of its progress. The reports come from a task beside the download, so
/// one can be under way when the download ends.
@Suite("Fetching an episode's audio")
struct AudioFetcherTests {
    /// Hears the progress, and is slow to take the first report from beside the download: it
    /// is held until `fetch` has said its last word, or for half a second. So the order that a
    /// slow machine meets now and then is met every time.
    private final class SlowListener: Sendable {
        private struct State {
            var begun = 0
            var heard: [Double] = []
        }

        private let state = Mutex(State())
        private let isOver = DispatchSemaphore(value: 0)
        private let reports = AsyncStream.makeStream(of: Void.self)

        /// What was heard, in the order in which it was taken.
        var heard: [Double] { state.withLock { $0.heard } }
        /// Whether a report has begun that is not taken yet.
        var isHearing: Bool { state.withLock { $0.begun > $0.heard.count } }

        func hear(_ fraction: Double) {
            let nth = state.withLock {
                $0.begun += 1
                return $0.begun
            }
            // The first is `fetch`'s own 0.
            if nth == 2 {
                reports.continuation.yield()
                // Not for ever: a `fetch` that waits for its reports has no last word before this one.
                _ = isOver.wait(timeout: .now() + 0.5)
            }
            state.withLock { $0.heard.append(fraction) }
            if fraction == 1 { isOver.signal() }
        }

        /// Returns once a report is being held.
        func holdsReport() async {
            for await _ in reports.stream { return }
        }
    }

    /// Fetches from a server that gives `answer` once a report is being held.
    private func fetch(_ answer: FakeAnswer, telling listener: SlowListener) async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "sonic-fetch-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let host = HandlerURLProtocol.serve { _ in
            await listener.holdsReport()
            return answer
        }
        let fetcher = AudioFetcher(session: URLSession(configuration: HandlerURLProtocol.configuration()))
        _ = try await fetcher.fetch(host.appending(path: "a.mp3"), into: folder) { listener.hear($0) }
    }

    @Test("a report that is under way when the audio has come does not follow the last one", .timeLimit(.minutes(1)))
    func lastIsLast() async throws {
        let listener = SlowListener()
        let audio = [UInt8](repeating: 7, count: 2000)
        try await fetch(
            FakeAnswer(headers: ["Content-Type": "audio/mpeg", "Content-Length": "\(audio.count)"], body: audio),
            telling: listener)
        #expect(!listener.isHearing)
        #expect(listener.heard.last == 1)
        #expect(listener.heard == listener.heard.sorted(), "it went back")
    }

    @Test("nothing more is told once a fetch has failed", .timeLimit(.minutes(1)))
    func quietAfterFailure() async throws {
        let listener = SlowListener()
        await #expect(throws: AudioFetcher.NoAudio.self) {
            try await fetch(FakeAnswer(headers: ["Content-Type": "text/html"], body: [1]), telling: listener)
        }
        #expect(!listener.isHearing)
    }
}
