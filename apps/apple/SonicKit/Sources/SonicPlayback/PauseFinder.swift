import AVFoundation
import Accelerate
import SonicModel

/// Finds the pauses in an episode that trim silence shortens.
///
/// The phone leaves this to its player (Media3's silence skipping), which looks
/// at the sound as it plays. AVPlayer has no such thing, but plays an edited
/// episode as well as a whole one, so here the file is gone through first (an hour
/// takes a second or two) and played with the middles of its pauses left out.
enum PauseFinder {
    /// Sound is judged in pieces of this many milliseconds.
    static let window: Int64 = 10
    /// A pause is shortened from this length on…
    static let shortest: Int64 = 500
    /// …to what is left after the last word and before the next.
    static let left: (after: Int64, before: Int64) = (180, 120)

    /// What to leave out, from the level of each window (dBFS, of its root mean square).
    ///
    /// Quiet is relative to the episode: 30 dB under its loud passages, within
    /// limits. A fixed level would cut the ends off words in a quiet recording,
    /// and find no pause in a noisy one.
    static func cuts(levels: [Float]) -> [Range<Int64>] {
        let sounding = levels.filter { $0 > -60 }.sorted()
        guard !sounding.isEmpty else { return [] }
        let loud = sounding[min(sounding.count - 1, sounding.count * 9 / 10)]
        let quiet = min(-35, max(-55, loud - 30))

        var cuts: [Range<Int64>] = []
        var start: Int?
        func end(at index: Int) {
            guard let from = start else { return }
            start = nil
            let pause = Int64(from) * window..<Int64(index) * window
            guard pause.upperBound - pause.lowerBound >= shortest else { return }
            cuts.append(pause.lowerBound + left.after..<pause.upperBound - left.before)
        }
        for (index, level) in levels.enumerated() {
            if level < quiet { start = start ?? index } else { end(at: index) }
        }
        end(at: levels.count)
        return cuts
    }

    /// One file is read at a time: there is one player to read them for.
    private static let reading = DispatchQueue(label: "sonic.pauses", qos: .userInitiated)

    /// The level of each window of the file's sound.
    static func levels(of asset: AVURLAsset) async throws -> [Float] {
        guard let track = try await asset.loadTracks(withMediaType: .audio).first,
            let format = try await track.load(.formatDescriptions).first?.audioStreamBasicDescription,
            format.mSampleRate > 0, format.mChannelsPerFrame > 0
        else { return [] }
        // Handed over: nothing else uses the track while this waits.
        nonisolated(unsafe) let sound = track
        return try await BlockingWork.run(on: reading) { isCancelled in
            try levels(of: sound, in: asset, format: format, isCancelled: isCancelled)
        }
    }

    /// Reads the whole track, waiting for AVFoundation as it goes: never on one of Swift's threads.
    private static func levels(
        of track: AVAssetTrack, in asset: AVAsset, format: AudioStreamBasicDescription, isCancelled: () -> Bool
    ) throws -> [Float] {
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(
            track: track,
            outputSettings: [
                AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true,
                AVLinearPCMIsNonInterleaved: false,
            ])
        output.alwaysCopiesSampleData = false
        reader.add(output)
        guard reader.startReading() else { throw reader.error ?? CocoaError(.fileReadUnknown) }

        // Of every window, all channels: which one is quiet does not matter.
        let samplesPerSecond = format.mSampleRate * Double(format.mChannelsPerFrame)
        var levels: [Float] = []
        var energy: Float = 0
        var inWindow = 0
        /// Where the window being filled ends, in samples from the start; reckoned
        /// anew for each, so a rate that 100 does not divide adds up no error.
        func windowEnd() -> Int { Int((Double(levels.count + 1) * samplesPerSecond / 100).rounded()) }
        var position = 0
        var end = windowEnd()
        while let buffer = output.copyNextSampleBuffer() {
            if isCancelled() { throw CancellationError() }
            try buffer.withAudioBufferList { list, _ in
                for part in list {
                    guard let data = part.mData?.assumingMemoryBound(to: Float.self) else { continue }
                    let count = Int(part.mDataByteSize) / MemoryLayout<Float>.size
                    var at = 0
                    while at < count {
                        let some = min(count - at, end - position)
                        var sum: Float = 0
                        vDSP_svesq(data + at, 1, &sum, vDSP_Length(some))
                        energy += sum
                        inWindow += some
                        at += some
                        position += some
                        if position == end {
                            levels.append(10 * log10(max(energy / Float(inWindow), 1e-12)))
                            (energy, inWindow) = (0, 0)
                            end = windowEnd()
                        }
                    }
                }
            }
        }
        if reader.status == .failed { throw reader.error ?? CocoaError(.fileReadUnknown) }
        return levels
    }

    /// The episode in `asset` with `edits` left out, ready to play. Nil when there is no sound in it.
    static func edited(_ asset: AVAsset, by edits: EditList) async throws -> AVComposition? {
        guard let source = try await asset.loadTracks(withMediaType: .audio).first else { return nil }
        let end = try await source.load(.timeRange).end
        let composition = AVMutableComposition()
        guard
            let track = composition.addMutableTrack(
                withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)
        else { return nil }
        var from = CMTime.zero
        for cut in edits.cuts {
            let start = CMTime(value: cut.lowerBound, timescale: 1000)
            guard start < end else { break }
            let kept = CMTimeRange(start: from, end: start)
            try track.insertTimeRange(kept, of: source, at: composition.duration)
            from = CMTime(value: cut.upperBound, timescale: 1000)
        }
        if from < end {
            try track.insertTimeRange(CMTimeRange(start: from, end: end), of: source, at: composition.duration)
        }
        return composition.copy() as? AVComposition
    }
}
