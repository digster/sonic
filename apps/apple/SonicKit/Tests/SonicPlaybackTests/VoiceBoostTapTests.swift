import AVFoundation
import Foundation
import SonicModel
import Testing

@testable import SonicPlayback

/// Voice boost inside the system's audio path, read back from it rather than heard.
@Suite("Voice boost in AVFoundation")
struct VoiceBoostTapTests {
    /// The level of the last second of a quiet tone played through a tap, in dBFS.
    private func level(isEnabled: Bool, channels: AVAudioChannelCount) async throws -> Double {
        let url = FileManager.default.temporaryDirectory.appending(path: "sonic-tap-\(UUID().uuidString).caf")
        defer { try? FileManager.default.removeItem(at: url) }
        let tone = VoiceBoostTests.tone(1000, -30, seconds: 8)
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: channels))
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(tone.count)))
        buffer.frameLength = buffer.frameCapacity
        for channel in 0..<Int(channels) {
            for (frame, sample) in tone.enumerated() { buffer.floatChannelData![channel][frame] = sample }
        }
        // The file is written, and closed, before it is read.
        try { try AVAudioFile(forWriting: url, settings: format.settings).write(from: buffer) }()

        let asset = AVURLAsset(url: url)
        nonisolated(unsafe) let tracks = try await asset.loadTracks(withMediaType: .audio)
        // Reading waits: with one test for each of Swift's threads, for ever.
        return try await BlockingWork.run(on: DispatchQueue(label: "sonic.tests.tap")) { _ in
            try Self.level(of: asset, tracks: tracks, isEnabled: isEnabled, channels: channels)
        }
    }

    private static func level(
        of asset: AVAsset, tracks: [AVAssetTrack], isEnabled: Bool, channels: AVAudioChannelCount
    ) throws -> Double {
        let tap = VoiceBoostTap()
        tap.isEnabled = isEnabled
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderAudioMixOutput(
            audioTracks: tracks,
            audioSettings: [
                AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true,
                AVLinearPCMIsNonInterleaved: false,
            ])
        let mix: AVAudioMix = try #require(tap.audioMix(for: tracks))
        output.audioMix = mix
        reader.add(output)
        #expect(reader.startReading())
        var samples: [Float] = []
        while let next = output.copyNextSampleBuffer() {
            try next.withAudioBufferList { list, _ in
                for part in list {
                    samples += UnsafeBufferPointer(
                        start: part.mData!.assumingMemoryBound(to: Float.self), count: Int(part.mDataByteSize) / 4)
                }
            }
        }
        let last = samples.suffix(44_100 * Int(channels))
        return 10 * log10(last.reduce(0.0) { $0 + Double($1) * Double($1) } / Double(last.count))
    }

    @Test("a quiet voice comes up to the level", arguments: [1, 2] as [AVAudioChannelCount])
    func boosted(channels: AVAudioChannelCount) async throws {
        #expect(abs(try await level(isEnabled: true, channels: channels) + 18) < 0.5)
    }

    @Test("off, the sound goes through as it is")
    func off() async throws {
        #expect(abs(try await level(isEnabled: false, channels: 1) + 30) < 0.05)
    }
}
