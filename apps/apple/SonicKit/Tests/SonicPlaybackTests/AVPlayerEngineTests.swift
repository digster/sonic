import AVFoundation
import Foundation
import Testing

@testable import SonicPlayback

/// The real engine on real files, with nothing played aloud: loading reports
/// the length, a seek reports the new place, and a file that is not there is
/// recognised as missing (what makes the player stream instead).
@Suite("AVPlayer engine")
@MainActor
struct AVPlayerEngineTests {
    /// Collects an engine's events, on the main actor where they arrive.
    @MainActor
    final class Events {
        var all: [EngineEvent] = []

        func first(where match: (EngineEvent) -> Bool, within seconds: Double = 10) async -> EngineEvent? {
            let deadline = Date.now.addingTimeInterval(seconds)
            while Date.now < deadline {
                if let found = all.first(where: match) { return found }
                try? await Task.sleep(for: .milliseconds(20))
            }
            return nil
        }
    }

    private func listen(_ engine: AVPlayerEngine) -> Events {
        let events = Events()
        engine.onEvent = { events.all.append($0) }
        return events
    }

    /// Three seconds of a quiet tone, as a CAF file in a folder of its own.
    private func toneFile() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: "sonic-engine-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appending(path: "tone.caf")
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1))
        let frames = AVAudioFrameCount(3 * 44_100)
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames))
        buffer.frameLength = frames
        let samples = try #require(buffer.floatChannelData?[0])
        for frame in 0..<Int(frames) {
            samples[frame] = 0.1 * sin(2 * .pi * 440 * Float(frame) / 44_100)
        }
        let file = try AVAudioFile(forWriting: url, settings: format.settings)
        try file.write(from: buffer)
        return url
    }

    @Test("loading a file reports its length, and a seek reports the new place")
    func loadAndSeek() async throws {
        let url = try toneFile()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let engine = AVPlayerEngine()
        let events = listen(engine)

        engine.load(url, startAt: 0)
        let duration = await events.first {
            if case .duration = $0 { true } else { false }
        }
        guard case .duration(let seconds) = duration else {
            Issue.record("no duration in \(events.all)")
            return
        }
        #expect(abs(seconds - 3) < 0.05)

        engine.seek(to: 1.5)
        let moved = await events.first {
            if case .time(let at) = $0 { abs(at - 1.5) < 0.05 } else { false }
        }
        #expect(moved != nil)
        #expect(abs(engine.currentTime - 1.5) < 0.05)
    }

    @Test("a start position is reached before anything plays")
    func startAt() async throws {
        let url = try toneFile()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let engine = AVPlayerEngine()
        let events = listen(engine)

        engine.load(url, startAt: 2)
        let reached = await events.first {
            if case .time(let at) = $0 { abs(at - 2) < 0.05 } else { false }
        }
        #expect(reached != nil)
    }

    @Test("a downloaded file that is gone fails as missing")
    func missingFile() async throws {
        let engine = AVPlayerEngine()
        let events = listen(engine)
        let gone = FileManager.default.temporaryDirectory.appending(path: "sonic-gone-\(UUID().uuidString).mp3")

        engine.load(gone, startAt: 0)
        engine.play(rate: 1)
        let failure = await events.first {
            if case .failed = $0 { true } else { false }
        }
        guard case .failed(let message, let isFileMissing) = failure else {
            Issue.record("no failure in \(events.all)")
            return
        }
        #expect(isFileMissing, "\(message)")
        engine.unload()
    }

    @Test("file-not-found errors are told apart from the others")
    func missingErrors() {
        #expect(AVPlayerEngine.isFileMissing(CocoaError(.fileReadNoSuchFile)))
        #expect(AVPlayerEngine.isFileMissing(POSIXError(.ENOENT)))
        #expect(AVPlayerEngine.isFileMissing(URLError(.fileDoesNotExist)))
        let wrapped = NSError(
            domain: AVFoundationErrorDomain, code: AVError.Code.fileFailedToParse.rawValue,
            userInfo: [NSUnderlyingErrorKey: POSIXError(.ENOENT) as NSError])
        #expect(AVPlayerEngine.isFileMissing(wrapped))
        #expect(!AVPlayerEngine.isFileMissing(URLError(.notConnectedToInternet)))
        #expect(!AVPlayerEngine.isFileMissing(nil))
        #expect(AVPlayerEngine.isGone(URL(filePath: "/nonexistent/sonic/a.mp3")))
        #expect(!AVPlayerEngine.isGone(URL(filePath: NSTemporaryDirectory())))
        #expect(!AVPlayerEngine.isGone(URL(string: "https://cdn.example.com/a.mp3")))
    }
}
