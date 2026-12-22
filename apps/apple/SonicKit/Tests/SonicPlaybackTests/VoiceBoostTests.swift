import Foundation
import SonicTestSupport
import Testing

@testable import SonicPlayback

extension VoiceBoost {
    /// Changes one channel, `size` samples at a time.
    func run(_ samples: inout [Float], size: Int = 4096) {
        samples.withUnsafeMutableBufferPointer { buffer in
            for start in stride(from: 0, to: buffer.count, by: size) {
                var channel = buffer.baseAddress! + start
                process(&channel, frames: min(size, buffer.count - start), stride: 1)
            }
        }
    }
}

/// Every case in fixtures/voice-boost; the phone makes and measures the same tones.
@Suite("Voice boost")
struct VoiceBoostTests {
    struct Case: Decodable, CustomTestStringConvertible {
        struct Tone: Decodable {
            let hz: Double
            let dbfs: Double
            let from: Double
            let to: Double
        }

        let name: String
        let enabled: Bool
        let sampleRate: Double
        let channels: Int
        let seconds: Double
        let tones: [Tone]
        let level: Double
        let tolerance: Double

        var testDescription: String { name }
    }

    private struct File: Decodable { let cases: [Case] }

    static let cases: [Case] = {
        // A file that cannot be read gives no cases, which `hasCases` reports.
        guard let bytes = try? RepoRoot.bytes("fixtures/voice-boost/cases.json"),
            let file = try? JSONDecoder().decode(File.self, from: Data(bytes))
        else { return [] }
        return file.cases
    }()

    static func tone(_ hz: Double, _ dbfs: Double, seconds: Double, rate: Double = 44_100) -> [Float] {
        (0..<Int(seconds * rate)).map {
            Float(2.0.squareRoot() * pow(10, dbfs / 20) * sin(2 * .pi * hz * Double($0) / rate))
        }
    }

    @Test("the shared cases are there")
    func hasCases() {
        #expect(!Self.cases.isEmpty)
    }

    @Test("every shared case", arguments: cases)
    func shared(_ given: Case) {
        let frames = Int(given.seconds * given.sampleRate)
        // Interleaved, as one of the two layouts the audio system uses; the engine's test has the other.
        var samples = [Float](repeating: 0, count: frames * given.channels)
        for tone in given.tones {
            let amplitude = 2.0.squareRoot() * pow(10, tone.dbfs / 20)
            for frame in Int(tone.from * given.sampleRate)..<Int(tone.to * given.sampleRate) {
                let value = Float(amplitude * sin(2 * .pi * tone.hz * Double(frame) / given.sampleRate))
                for channel in 0..<given.channels { samples[frame * given.channels + channel] += value }
            }
        }
        let boost = VoiceBoost(sampleRate: given.sampleRate, channels: given.channels)
        boost.isEnabled = given.enabled
        samples.withUnsafeMutableBufferPointer { buffer in
            let channels = (0..<given.channels).map { buffer.baseAddress! + $0 }
            boost.process(channels, frames: frames, stride: given.channels)
        }
        let last = samples.suffix(Int(given.sampleRate) * given.channels)
        let level = 10 * log10(last.reduce(0.0) { $0 + Double($1) * Double($1) } / Double(last.count))
        #expect(abs(level - given.level) <= given.tolerance, "\(level) dBFS")
        if given.enabled { #expect(samples.lazy.map(abs).max()! <= 0.8913) }
    }

    @Test("the result does not depend on how the sound is cut")
    func buffers() {
        var whole = Self.tone(1000, -30, seconds: 3)
        var cut = whole
        for (size, keyPath) in [(whole.count, true), (777, false)] {
            let boost = VoiceBoost(sampleRate: 44_100, channels: 1)
            boost.isEnabled = true
            if keyPath { boost.run(&whole, size: size) } else { boost.run(&cut, size: size) }
        }
        #expect(whole == cut)
    }

    @Test("turning it on and off makes no step in the sound")
    func fades() {
        let boost = VoiceBoost(sampleRate: 44_100, channels: 1, startingGainDB: 12)
        let tone = Self.tone(200, -30, seconds: 1)
        var parts = [Array(tone[..<11_025]), Array(tone[11_025..<22_050]), Array(tone[22_050...])]
        for index in parts.indices {
            boost.isEnabled = index == 1
            boost.run(&parts[index])
        }
        let sound = parts.flatMap(\.self)
        let largest = zip(sound, sound.dropFirst()).map { abs($1 - $0) }.max()!
        // A 200 Hz tone at -18 dBFS moves by 0.0051 from one sample to the next.
        #expect(largest < 0.006)
        #expect(sound.last == tone.last)
    }

    @Test("after a seek the gain is as it was")
    func seek() {
        let boost = VoiceBoost(sampleRate: 8000, channels: 1)
        boost.isEnabled = true
        var tone = Self.tone(500, -30, seconds: 6, rate: 8000)
        boost.run(&tone)
        let gain = boost.gainDB
        #expect(gain > 10)
        boost.startAfresh()
        #expect(boost.gainDB == gain)
    }
}
