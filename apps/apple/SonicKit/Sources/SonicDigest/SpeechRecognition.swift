import AVFoundation
import Foundation
import SonicModel
import Speech

/// What was heard in an episode.
public struct Heard: Sendable, Equatable {
    public var lines: [SpokenLine]
    /// How long the audio is, as a player says.
    public var audioMs: Int64

    public init(lines: [SpokenLine], audioMs: Int64) {
        self.lines = lines
        self.audioMs = audioMs
    }
}

/// Turns an episode's audio into text. The app's is macOS's own; tests know what is said.
public protocol SpeechRecognition: Sendable {
    /// `onProgress` hears how much of it has been listened to, from 0 to 1.
    func listen(
        to file: URL, language: Locale.Language, onProgress: @escaping @Sendable (Double) -> Void
    ) async throws -> Heard
}

/// Why an episode could not be listened to, written to be shown.
public struct DigestProblem: Error, Equatable {
    public let message: String

    public init(_ message: String) { self.message = message }
}

/// macOS's speech recognition, on this Mac: an hour takes about half a minute.
@available(macOS 26, iOS 26, *)
public struct AppleSpeech: SpeechRecognition {
    public init() {}

    public func listen(
        to file: URL, language: Locale.Language, onProgress: @escaping @Sendable (Double) -> Void
    ) async throws -> Heard {
        // A feed that says "en" means nobody's English in particular: this Mac's will do.
        let region =
            language.region
            ?? (language.languageCode == Locale.current.language.languageCode
                ? Locale.current.region : nil)
        let wanted = Locale(languageCode: language.languageCode, languageRegion: region)
        guard let locale = await SpeechTranscriber.supportedLocale(equivalentTo: wanted) else {
            throw DigestProblem("macOS cannot write down this episode’s language yet.")
        }
        let transcriber = SpeechTranscriber(
            locale: locale, transcriptionOptions: [], reportingOptions: [], attributeOptions: [])
        // The language's model comes from Apple, the first time.
        if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
            SonicLog.digest.info("fetching speech recognition for \(locale.identifier, privacy: .public)")
            try await request.downloadAndInstall()
        }
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else {
            throw DigestProblem("macOS’s speech recognition is not ready. Try again later.")
        }

        let asset = AVURLAsset(url: file)
        let length = try await asset.load(.duration).seconds
        guard length.isFinite, length > 0 else { throw DigestProblem("There is no sound in this episode.") }
        let sound = try await EpisodeSound(asset, as: format)
        let analyzer = SpeechAnalyzer(
            modules: [transcriber], options: .init(priority: .utility, modelRetention: .whileInUse))

        async let lines = Self.lines(from: transcriber, of: length, onProgress)
        do {
            let end = try await analyzer.analyzeSequence(AsyncThrowingStream(unfolding: { try await sound.next() }))
            if let end {
                try await analyzer.finalizeAndFinish(through: end)
            } else {
                await analyzer.cancelAndFinishNow()
            }
        } catch {
            // Else what waits for lines would wait for ever.
            await analyzer.cancelAndFinishNow()
            throw error
        }
        return Heard(lines: try await lines, audioMs: Int64((length * 1000).rounded()))
    }

    private static func lines(
        from transcriber: SpeechTranscriber, of length: Double, _ onProgress: @Sendable (Double) -> Void
    ) async throws -> [SpokenLine] {
        var lines: [SpokenLine] = []
        for try await result in transcriber.results {
            let (start, end) = (result.range.start.seconds, result.range.end.seconds)
            guard start.isFinite, end.isFinite else { continue }
            let line = SpokenLine(
                startMs: Int64((start * 1000).rounded()), endMs: Int64((end * 1000).rounded()),
                text: String(result.text.characters))
            if !line.text.isEmpty { lines.append(line) }
            onProgress(min(1, end / length))
        }
        return lines
    }
}

/// An episode's sound, a piece at a time. `AVAudioFile` gives up on some files of varying
/// bit rate before their end; what players use does not.
@available(macOS 26, iOS 26, *)
final class EpisodeSound: @unchecked Sendable {  // Only ever read on `reading`.
    private let reader: AVAssetReader
    private let output: AVAssetReaderTrackOutput
    private let format: AVAudioFormat
    /// Reading waits for AVFoundation, which must not happen on Swift's own threads.
    private let reading = DispatchQueue(label: "sonic.digest.sound", qos: .utility)

    init(_ asset: AVURLAsset, as format: AVAudioFormat) async throws {
        guard let track = try await asset.loadTracks(withMediaType: .audio).first else {
            throw DigestProblem("There is no sound in this episode.")
        }
        self.format = format
        reader = try AVAssetReader(asset: asset)
        output = AVAssetReaderTrackOutput(track: track, outputSettings: format.settings)
        output.alwaysCopiesSampleData = false
        reader.add(output)
        guard reader.startReading() else { throw reader.error ?? CocoaError(.fileReadUnknown) }
    }

    /// Nil at the end.
    func next() async throws -> AnalyzerInput? {
        try Task.checkCancellation()
        return try await BlockingWork.run(on: reading) { [self] _ in
            guard let piece = output.copyNextSampleBuffer() else {
                if reader.status == .failed { throw reader.error ?? CocoaError(.fileReadUnknown) }
                return nil
            }
            let frames = AVAudioFrameCount(CMSampleBufferGetNumSamples(piece))
            guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: max(1, frames)) else { return nil }
            buffer.frameLength = frames
            CMSampleBufferCopyPCMDataIntoAudioBufferList(
                piece, at: 0, frameCount: Int32(frames), into: buffer.mutableAudioBufferList)
            // With its place, or a gap in the file would move all that follows it.
            return AnalyzerInput(buffer: buffer, bufferStartTime: CMSampleBufferGetPresentationTimeStamp(piece))
        }
    }
}
