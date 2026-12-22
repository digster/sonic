import Foundation
import Synchronization

/// Brings speech to one level: takes out rumble, lifts consonants a little,
/// evens out quiet and loud, and never passes -1 dBFS. The chain and its cases
/// are shared with the phone (fixtures/voice-boost); the names below are the
/// README's.
///
/// `process` runs on the audio system's own thread, which must never wait: it
/// takes no lock, allocates nothing and touches no reference counts but its own.
/// Other threads use `isEnabled` and `gainDB` alone.
final class VoiceBoost: @unchecked Sendable {
    private let channels: Int
    private var highPass: Biquad
    private var presence: Biquad
    /// Two numbers a channel for each filter, then the frame being worked on.
    private let memory: UnsafeMutablePointer<Double>

    private let levelRate: Double
    private let releaseRate: Double
    private let fadeStep: Double
    private let step: Int

    private var meanSquare = 0.0
    private var inStep = 0
    private var lastLevel = -Double.infinity
    private var gain: Double
    // The gain goes from one to the other over a step.
    private var from: Double
    private var to: Double
    private var limit = 1.0
    private var wetness = 0.0

    private let enabled = Atomic(false)
    private let sharedGain: Atomic<UInt64>

    /// Whether the sound is changed; it fades in and out over 20 ms.
    var isEnabled: Bool {
        get { enabled.load(ordering: .relaxed) }
        set { enabled.store(newValue, ordering: .relaxed) }
    }

    /// The gain now, in dB.
    var gainDB: Double { Double(bitPattern: sharedGain.load(ordering: .relaxed)) }

    /// `startingGainDB`: that of the same show, played until now.
    init(sampleRate: Double, channels: Int, startingGainDB: Double = 0) {
        self.channels = channels
        highPass = .highPass(sampleRate: sampleRate, frequency: 80, q: 0.7071)
        presence = .peak(sampleRate: sampleRate, frequency: min(3000, 0.4 * sampleRate), q: 0.9, gainDB: 3)
        memory = .allocate(capacity: 5 * channels)
        memory.initialize(repeating: 0, count: 5 * channels)
        levelRate = 1 - exp(-1 / (sampleRate * 0.4))
        releaseRate = 1 - exp(-1 / (sampleRate * 0.1))
        fadeStep = 1 / (0.02 * sampleRate)
        step = Int((sampleRate / 100).rounded())
        gain = startingGainDB
        sharedGain = Atomic(startingGainDB.bitPattern)
        from = Self.amplitude(startingGainDB)
        to = from
    }

    deinit { memory.deallocate() }

    /// Changes `frames` samples of each channel, from -1 to 1, in place.
    /// `samples[c]` points at the first of channel `c`, and the next is `stride` on.
    func process(_ samples: UnsafePointer<UnsafeMutablePointer<Float>>, frames: Int, stride: Int) {
        let isOn = isEnabled
        guard isOn || wetness > 0 else { return }
        if wetness == 0 { startAfresh() }
        let wet = memory + 4 * channels
        for frame in 0..<frames {
            var square = 0.0
            for channel in 0..<channels {
                let filters = memory + 4 * channel
                let sample = presence.next(
                    highPass.next(Double(samples[channel][frame * stride]), filters), filters + 2)
                wet[channel] = sample
                square += sample * sample
            }
            meanSquare += levelRate * (square / Double(channels) - meanSquare)

            inStep += 1
            let gain = from + (to - from) * Double(inStep) / Double(step)
            if inStep == step { nextStep() }

            var peak = 0.0
            for channel in 0..<channels {
                wet[channel] *= gain
                peak = max(peak, abs(wet[channel]))
            }
            limit += (1 - limit) * releaseRate
            if peak * limit > Self.ceiling { limit = Self.ceiling / peak }

            wetness = isOn ? min(1, wetness + fadeStep) : max(0, wetness - fadeStep)
            for channel in 0..<channels {
                let dry = Double(samples[channel][frame * stride])
                samples[channel][frame * stride] = Float(dry + wetness * (wet[channel] * limit - dry))
            }
        }
    }

    /// After a seek: what was heard before says nothing about what comes now, but the show is the same.
    func startAfresh() {
        memory.update(repeating: 0, count: 5 * channels)
        meanSquare = 0
        limit = 1
        inStep = 0
        lastLevel = -.infinity
        from = Self.amplitude(gain)
        to = from
    }

    private func nextStep() {
        inStep = 0
        from = to
        let level = meanSquare > 0 ? 10 * log10(meanSquare) : -.infinity
        let stops = lastLevel - level > Self.fallPerStep
        lastLevel = level
        guard level > Self.gate else { return }
        let wanted = min(Self.highestGain, max(Self.lowestGain, Self.target - level))
        if stops, wanted > gain { return }
        gain += min(Self.upPerStep, max(-Self.downPerStep, wanted - gain))
        to = Self.amplitude(gain)
        sharedGain.store(gain.bitPattern, ordering: .relaxed)
    }

    // In dB, but for the last.
    private static let target = -18.0
    private static let gate = -50.0
    private static let lowestGain = -6.0
    private static let highestGain = 15.0
    private static let upPerStep = 0.03
    private static let downPerStep = 0.12
    /// The level falls faster than this only when the sound stops.
    private static let fallPerStep = 0.08
    private static let ceiling = 0.891

    private static func amplitude(_ db: Double) -> Double { pow(10, db / 20) }
}

/// A second-order filter ("RBJ cookbook"). What it remembers is the caller's: two numbers for each channel.
private struct Biquad {
    private let b0: Double
    private let b1: Double
    private let b2: Double
    private let a1: Double
    private let a2: Double

    private init(b: (Double, Double, Double), a: (Double, Double, Double)) {
        (b0, b1, b2) = (b.0 / a.0, b.1 / a.0, b.2 / a.0)
        (a1, a2) = (a.1 / a.0, a.2 / a.0)
    }

    func next(_ sample: Double, _ memory: UnsafeMutablePointer<Double>) -> Double {
        let out = b0 * sample + memory[0]
        memory[0] = b1 * sample - a1 * out + memory[1]
        memory[1] = b2 * sample - a2 * out
        return out
    }

    static func highPass(sampleRate: Double, frequency: Double, q: Double) -> Biquad {
        let w = 2 * .pi * frequency / sampleRate
        let (alpha, c) = (sin(w) / (2 * q), cos(w))
        return Biquad(b: ((1 + c) / 2, -(1 + c), (1 + c) / 2), a: (1 + alpha, -2 * c, 1 - alpha))
    }

    static func peak(sampleRate: Double, frequency: Double, q: Double, gainDB: Double) -> Biquad {
        let w = 2 * .pi * frequency / sampleRate
        let (alpha, c) = (sin(w) / (2 * q), cos(w))
        let a = pow(10, gainDB / 40)
        return Biquad(b: (1 + alpha * a, -2 * c, 1 - alpha * a), a: (1 + alpha / a, -2 * c, 1 - alpha / a))
    }
}
