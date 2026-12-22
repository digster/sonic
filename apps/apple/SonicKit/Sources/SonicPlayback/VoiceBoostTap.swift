import AVFoundation
import MediaToolbox
import SonicModel
import Synchronization

/// Puts `VoiceBoost` into what an `AVPlayerItem` plays, through an audio
/// processing tap: the system hands over the sound on its own thread, a few
/// milliseconds at a time.
///
/// One of these belongs to an engine and outlives its items, so the gain found for
/// an episode is there for the next item of it (after trimming its pauses, say).
final class VoiceBoostTap: Sendable {
    /// Set on the main actor, read on the audio thread.
    private let enabled = Atomic(false)
    /// The gain now, in dB, as bits: where another item of the same episode starts.
    private let gain = Atomic(Double.zero.bitPattern)

    var isEnabled: Bool {
        get { enabled.load(ordering: .relaxed) }
        set { enabled.store(newValue, ordering: .relaxed) }
    }

    /// The gain now, in dB; 0 until there is something to turn up or down.
    var gainDB: Double { Double(bitPattern: gain.load(ordering: .relaxed)) }

    /// The next item is another episode: its show has a level of its own.
    func startAnotherEpisode() { gain.store(Double.zero.bitPattern, ordering: .relaxed) }

    /// What to set as the item's `audioMix`, for sound from `tracks`; nil when the system refuses.
    func audioMix(for tracks: [AVAssetTrack]) -> AVAudioMix? {
        let parameters = tracks.compactMap { track -> AVAudioMixInputParameters? in
            guard let tap = makeTap() else { return nil }
            let parameters = AVMutableAudioMixInputParameters(track: track)
            parameters.audioTapProcessor = tap
            return parameters
        }
        guard !parameters.isEmpty else { return nil }
        let mix = AVMutableAudioMix()
        mix.inputParameters = parameters
        return mix
    }

    /// What one tap keeps: made by `prepare`, used by `process`, both on the audio system's threads, never at once.
    private final class State {
        let owner: VoiceBoostTap
        var boost: VoiceBoost?
        var channels = 0
        var isInterleaved = false

        init(_ owner: VoiceBoostTap) { self.owner = owner }
    }

    private static func state(_ tap: MTAudioProcessingTap) -> State {
        Unmanaged<State>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).takeUnretainedValue()
    }

    private func makeTap() -> MTAudioProcessingTap? {
        var callbacks = MTAudioProcessingTapCallbacks(
            version: kMTAudioProcessingTapCallbacksVersion_0,
            // The tap owns its state, until `finalize`.
            clientInfo: Unmanaged.passRetained(State(self)).toOpaque(),
            init: { _, clientInfo, storage in storage.pointee = clientInfo },
            finalize: { tap in Unmanaged<State>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).release() },
            prepare: { tap, _, format in
                let state = VoiceBoostTap.state(tap)
                let format = format.pointee
                let isFloat = format.mFormatFlags & kAudioFormatFlagIsFloat != 0 && format.mBitsPerChannel == 32
                guard isFloat, format.mFormatID == kAudioFormatLinearPCM, format.mChannelsPerFrame > 0 else { return }
                state.channels = Int(format.mChannelsPerFrame)
                state.isInterleaved = format.mFormatFlags & kAudioFormatFlagIsNonInterleaved == 0
                state.boost = VoiceBoost(
                    sampleRate: format.mSampleRate, channels: state.channels,
                    startingGainDB: Double(bitPattern: state.owner.gain.load(ordering: .relaxed)))
            },
            unprepare: { tap in VoiceBoostTap.state(tap).boost = nil },
            process: { tap, frames, _, buffers, framesOut, flagsOut in
                let status = MTAudioProcessingTapGetSourceAudio(tap, frames, buffers, flagsOut, nil, framesOut)
                guard status == noErr else { return }
                VoiceBoostTap.process(
                    VoiceBoostTap.state(tap), UnsafeMutableAudioBufferListPointer(buffers), Int(framesOut.pointee),
                    isStart: flagsOut.pointee & kMTAudioProcessingTapFlag_StartOfStream != 0)
            })
        var tap: MTAudioProcessingTap?
        let status = MTAudioProcessingTapCreate(
            kCFAllocatorDefault, &callbacks, kMTAudioProcessingTapCreationFlag_PreEffects, &tap)
        guard status == noErr else {
            SonicLog.player.error("no audio tap, so no voice boost: \(status)")
            if let info = callbacks.clientInfo { Unmanaged<State>.fromOpaque(info).release() }
            return nil
        }
        return tap
    }

    /// On the audio thread: nothing here waits or allocates.
    private static func process(
        _ state: State, _ buffers: UnsafeMutableAudioBufferListPointer, _ frames: Int, isStart: Bool
    ) {
        guard let boost = state.boost, frames > 0 else { return }
        boost.isEnabled = state.owner.isEnabled
        // The start of the item, or a seek in it.
        if isStart { boost.startAfresh() }
        withUnsafeTemporaryAllocation(of: UnsafeMutablePointer<Float>.self, capacity: state.channels) { samples in
            for channel in 0..<state.channels {
                let buffer = state.isInterleaved ? 0 : channel
                guard buffer < buffers.count, let data = buffers[buffer].mData else { return }
                let first = data.assumingMemoryBound(to: Float.self)
                samples.initializeElement(at: channel, to: state.isInterleaved ? first + channel : first)
            }
            boost.process(samples.baseAddress!, frames: frames, stride: state.isInterleaved ? state.channels : 1)
        }
        if boost.isEnabled { state.owner.gain.store(boost.gainDB.bitPattern, ordering: .relaxed) }
    }
}
