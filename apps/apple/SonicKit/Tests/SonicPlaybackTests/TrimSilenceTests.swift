import AVFoundation
import Foundation
import Testing

@testable import SonicPlayback

/// What trim silence leaves out, the arithmetic of it, and the real engine
/// playing an episode with its pauses shortened (muted).
@Suite("Trim silence")
struct TrimSilenceTests {
    private func levels(_ parts: (db: Float, seconds: Double)...) -> [Float] {
        parts.flatMap { Array(repeating: $0.db, count: Int(($0.seconds * 100).rounded())) }
    }

    @Test("a pause of half a second or more is shortened to 0.3 s, a shorter one is left")
    func pauses() {
        #expect(
            PauseFinder.cuts(levels: levels((-20, 1), (-70, 0.8), (-20, 1), (-70, 0.49), (-20, 1))) == [1180..<1680])
        #expect(PauseFinder.cuts(levels: levels((-20, 1), (-70, 0.5), (-20, 1))) == [1180..<1380])
    }

    @Test("pauses at the start and the end count too")
    func ends() {
        #expect(PauseFinder.cuts(levels: levels((-70, 2), (-20, 5), (-70, 3))) == [180..<1880, 7180..<9880])
    }

    @Test("what is quiet depends on how loud the episode is, within limits")
    func threshold() {
        // 25 dB under the voice is a quiet voice, or music; 35 dB is a pause.
        #expect(PauseFinder.cuts(levels: levels((-15, 5), (-40, 1), (-15, 5))) == [])
        #expect(PauseFinder.cuts(levels: levels((-15, 5), (-50, 1), (-15, 5))) == [5180..<5880])
        // A quiet recording: its pauses are quieter still.
        #expect(PauseFinder.cuts(levels: levels((-30, 5), (-52, 1), (-30, 5))) == [])
        #expect(PauseFinder.cuts(levels: levels((-30, 5), (-61, 1), (-30, 5))) == [5180..<5880])
        #expect(PauseFinder.cuts(levels: levels((-100, 60))) == [])
        #expect(PauseFinder.cuts(levels: []) == [])
    }

    @Test("places in the episode and time played go back and forth")
    func arithmetic() {
        let edits = EditList(cuts: [1000..<1500, 3000..<4000], length: 10)
        #expect(edits.saves == 1.5)
        for (place, played) in [(0.0, 0.0), (0.9, 0.9), (1.5, 1.0), (2.0, 1.5), (4.0, 2.5), (10.0, 8.5)] {
            #expect(edits.played(at: place) == played)
            #expect(edits.place(at: played) == place)
        }
        #expect(edits.place(at: 8.6) == 10)
        // Inside a cut there is nothing to play: it is where the cut is.
        #expect(edits.played(at: 1.2) == 1.0 && edits.played(at: 3.999) == 2.5)
        let none = EditList(cuts: [], length: 10)
        #expect(none.played(at: 7) == 7 && none.place(at: 7) == 7 && none.saves == 0)
    }

    /// A second of tone, a second of silence, and so on.
    private func file(_ name: String, settings: [String: Any], seconds: Double = 10) throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: "sonic-trim-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appending(path: name)
        let file = try AVAudioFile(forWriting: url, settings: settings)
        let format = file.processingFormat
        let rate = format.sampleRate
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(seconds * rate)))
        buffer.frameLength = buffer.frameCapacity
        for channel in 0..<Int(format.channelCount) {
            for frame in 0..<Int(buffer.frameLength) {
                let isTone = Int(Double(frame) / rate) % 2 == 0
                buffer.floatChannelData![channel][frame] =
                    isTone ? 0.2 * Float(sin(2 * .pi * 440 * Double(frame) / rate)) : 0
            }
        }
        try file.write(from: buffer)
        return url
    }

    private static func aac(_ rate: Double, _ channels: Int) -> [String: Any] {
        [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: rate, AVNumberOfChannelsKey: channels]
    }

    @Test(
        "the pauses of a real file are found where they are, whatever its rate",
        arguments: [(44_100, 2), (22_050, 1), (48_000, 1)])
    func realFile(rate: Int, channels: Int) async throws {
        let url = try file("a.m4a", settings: Self.aac(Double(rate), channels))
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let asset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        let cuts = PauseFinder.cuts(levels: try await PauseFinder.levels(of: asset))
        #expect(cuts.count == 5)
        for (index, cut) in cuts.enumerated() {
            #expect(abs(Double(cut.lowerBound) / 1000 - (Double(index) * 2 + 1.18)) < 0.04)
        }
        let edits = EditList(cuts: cuts, length: 10)
        let edited = try #require(try await PauseFinder.edited(asset, by: edits))
        let length = try await edited.load(.duration).seconds
        #expect(abs(length - (10 - edits.saves)) < 0.05)
    }

    /// Reading a file waits for AVFoundation, which needs threads of its own to answer.
    /// Waiting on Swift's few threads (one for each core) took them all, and nothing
    /// went on, ever: on a Mac with three cores, these tests alone were enough.
    @Test("more files than the Mac has cores can be read at once")
    func manyFiles() async throws {
        let url = try file("a.m4a", settings: Self.aac(44_100, 1))
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let count = ProcessInfo.processInfo.activeProcessorCount * 2
        let found = try await withThrowingTaskGroup(of: Int.self) { group in
            for _ in 0..<count {
                group.addTask { PauseFinder.cuts(levels: try await PauseFinder.levels(of: AVURLAsset(url: url))).count }
            }
            return try await group.reduce(into: []) { $0.append($1) }
        }
        #expect(found == Array(repeating: 5, count: count))
    }

    /// Waits for `condition` while the engine works.
    @MainActor
    private func until(_ seconds: Double = 10, _ condition: () -> Bool) async -> Bool {
        let deadline = Date.now.addingTimeInterval(seconds)
        while Date.now < deadline {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(20))
        }
        return false
    }

    /// What an engine reports.
    @MainActor
    private final class Reports {
        var times: [Double] = []
        var durations: [Double] = []
        var hasEnded = false

        init(_ engine: AVPlayerEngine) {
            engine.onEvent = { [unowned self] event in
                switch event {
                case .time(let time): times.append(time)
                case .duration(let duration): durations.append(duration)
                case .ended: hasEnded = true
                default: break
                }
            }
        }
    }

    // How long the pauses take to find depends on how busy the Mac is, so neither
    // of these tests looks at a clock.

    @Test("the engine plays a trimmed file sooner to its end, in the episode's own time")
    @MainActor
    func trimmed() async throws {
        let url = try file("a.m4a", settings: Self.aac(44_100, 1))
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let engine = AVPlayerEngine()
        let reports = Reports(engine)
        engine.setVolume(0)
        engine.setSound(SoundSettings(trimsSilence: true, boostsVoice: true))
        engine.load(url, startAt: 0)
        #expect(await until { engine.isTrimmed && !reports.durations.isEmpty })
        engine.play(rate: 2)
        #expect(await until(20) { reports.hasEnded })
        // It reports for every half second played: from 2 s to 9.5 s that is 15 times in
        // the whole episode, and 10 with the pauses shortened.
        let times = reports.times
        #expect(times.count { (2..<9.5).contains($0) } <= 12, "\(times)")
        #expect(times == times.sorted(), "\(times)")
        #expect(times.last.map { $0 > 8 } ?? false)
        #expect(reports.durations.allSatisfy { abs($0 - 10) < 0.1 })
        engine.unload()
    }

    @Test("a trimmed file takes over while the whole one plays, without going back")
    @MainActor
    func takeOver() async throws {
        let url = try file("a.m4a", settings: Self.aac(44_100, 1), seconds: 60)
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let engine = AVPlayerEngine()
        let reports = Reports(engine)
        engine.setVolume(0)
        engine.setSound(SoundSettings(trimsSilence: true))
        engine.load(url, startAt: 0)
        engine.play(rate: 2)
        #expect(await until(20) { engine.isTrimmed })
        let place = engine.currentTime
        // Inside a pause: they are from every odd second to the next even one.
        #expect(Int(place) % 2 == 1)
        #expect(await until { (reports.times.last ?? 0) > place + 1 })
        #expect(reports.times == reports.times.sorted(), "\(reports.times)")
        engine.unload()
    }

    @Test("paused, it is trimmed at once and stays in its place; turned off, it is whole again there")
    @MainActor
    func paused() async throws {
        let url = try file("a.m4a", settings: Self.aac(44_100, 1))
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let engine = AVPlayerEngine()
        engine.setSound(SoundSettings(trimsSilence: true))
        engine.load(url, startAt: 6.5)
        #expect(await until { engine.isTrimmed })
        #expect(await until { abs(engine.currentTime - 6.5) < 0.05 })
        engine.seek(to: 8.25)
        #expect(await until { abs(engine.currentTime - 8.25) < 0.05 })
        engine.setSound(SoundSettings())
        #expect(!engine.isTrimmed)
        #expect(await until { abs(engine.currentTime - 8.25) < 0.05 })
        engine.unload()
    }
}
