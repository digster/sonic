import AVFoundation
import Foundation
import SonicLibrary
import SonicModel
import SonicWebTestSupport
import Synchronization
import Testing

@testable import SonicPlayback

/// A clip cut out of a real file, and what the sheet does with it. The rules of the range
/// are fixtures/clips'.
@Suite("Making a clip")
struct ClipMakerTests {
    /// Twenty seconds: silence, with a tone from 8 s to 12 s.
    private func episode(in folder: URL) throws -> URL {
        let url = folder.appending(path: "episode.m4a")
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44_100.0, AVNumberOfChannelsKey: 1,
        ]
        let file = try AVAudioFile(forWriting: url, settings: settings)
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 20 * 44_100))
        buffer.frameLength = buffer.frameCapacity
        for frame in 0..<Int(buffer.frameLength) {
            let second = Double(frame) / 44_100
            buffer.floatChannelData![0][frame] =
                (8..<12).contains(second) ? 0.3 * Float(sin(2 * .pi * 440 * second)) : 0
        }
        try file.write(from: buffer)
        return url
    }

    private func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: "sonic-clips-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func playable(_ audio: URL) -> PlayableEpisode {
        PlayableEpisode(
            ref: EpisodeRef(showID: "p", guid: "a"), title: "Rye: slowly", showTitle: "Our Daily Bread",
            audioURL: audio, isDownloaded: true, artworkURL: nil, durationSec: 20, resumeAtSec: 0,
            playbackSpeed: nil, chaptersURL: nil)
    }

    @Test("a clip has the stretch that was asked for, its name and what it is from")
    func cut() async throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let maker = ClipMaker(folder: folder.appending(path: "clips"))
        let file = try await maker.make(
            Clip(startSec: 6, endSec: 14), of: playable(try episode(in: folder)))
        #expect(file.lastPathComponent == "Rye slowly (0.06).m4a")

        let asset = AVURLAsset(url: file, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        #expect(abs(try await asset.load(.duration).seconds - 8) < 0.1)
        // The tone is where it should be: from 2 s to 6 s of the clip.
        let levels = try await PauseFinder.levels(of: asset)
        let sounding = levels.indices.filter { levels[$0] > -30 }
        #expect(abs(Double(try #require(sounding.first)) / 100 - 2) < 0.06)
        #expect(abs(Double(try #require(sounding.last)) / 100 - 6) < 0.06)
        var texts: [String] = []
        for item in try await asset.load(.commonMetadata) {
            if let text = try await item.load(.stringValue) { texts.append(text) }
        }
        #expect(Set(texts).isSuperset(of: ["Rye: slowly", "Our Daily Bread"]))
    }

    @Test("an episode that is not downloaded is fetched, once for as many clips as are cut")
    func stream() async throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let audio = Array(try Data(contentsOf: episode(in: folder)))
        let asked = Mutex(0)
        let host = HandlerURLProtocol.serve { request in
            asked.withLock { $0 += 1 }
            guard request.path == ["a"] else {
                return FakeAnswer(headers: ["Content-Type": "text/html"], body: Array("Please subscribe".utf8))
            }
            return FakeAnswer(
                headers: ["Content-Type": "audio/x-m4a", "Content-Length": "\(audio.count)"], body: audio)
        }
        let clips = folder.appending(path: "clips")
        let maker = ClipMaker(folder: clips, configuration: HandlerURLProtocol.configuration())
        let episode = playable(host.appending(path: "a"))
        let heard = Mutex<[Double]>([])
        for start: Int64 in [2, 9] {
            let file = try await maker.make(Clip(startSec: start, endSec: start + 5), of: episode) { fraction in
                heard.withLock { $0.append(fraction) }
            }
            #expect(FileManager.default.fileExists(atPath: file.path))
        }
        #expect(asked.withLock { $0 } == 1)
        #expect(heard.withLock { $0.first } == 0 && heard.withLock { $0.last } == 1)

        // The clips stay for the app they were shared with; the episode does not.
        await maker.forget()
        let left = try FileManager.default.contentsOfDirectory(atPath: clips.path)
        #expect(left.count == 2 && !left.contains { $0.hasPrefix("episode") })

        await #expect(throws: ClipMaker.Failure.noAudio) {
            _ = try await maker.make(
                Clip(startSec: 0, endSec: 5), of: playable(host.appending(path: "paywall")))
        }
    }

    @Test("what is no audio is not cut, and leaves nothing behind")
    func broken() async throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let audio = folder.appending(path: "a.mp3")
        try Data("not sound".utf8).write(to: audio)
        let clips = folder.appending(path: "clips")
        await #expect(throws: ClipMaker.Failure.notCut) {
            _ = try await ClipMaker(folder: clips).make(Clip(startSec: 0, endSec: 5), of: playable(audio))
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: clips.path).isEmpty)
    }
}

@Suite("The clip sheet's work")
@MainActor
struct ClipEditorTests {
    private final class HeardSound: ClipListening {
        var onEnd: () -> Void = {}
        var heard: [String] = []
        var isPlaying = false

        func play(_ file: URL) {
            heard.append(file.lastPathComponent)
            isPlaying = true
        }

        func stop() { isPlaying = false }
    }

    private final class Cuts {
        var asked: [Clip] = []
        var fails = false
        var waits: CheckedContinuation<Void, Never>?
        var isSlow = false
    }

    private let sound = HeardSound()
    private let cuts = Cuts()

    private func editor(moment: Int64 = 754, duration: Int64? = 2640) -> ClipEditor {
        ClipEditor(momentSec: moment, durationSec: duration, sound: sound) { [cuts] clip, _ in
            cuts.asked.append(clip)
            if cuts.isSlow { await withCheckedContinuation { cuts.waits = $0 } }
            if cuts.fails { throw ClipMaker.Failure.noAudio }
            let file = FileManager.default.temporaryDirectory
                .appending(path: "\(clip.startSec)-\(clip.endSec)-\(UUID().uuidString)")
            try Data().write(to: file)
            return file
        }
    }

    private func until(_ condition: () -> Bool) async -> Bool {
        for _ in 0..<500 {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(5))
        }
        return false
    }

    @Test("what was heard is what is shared, cut once")
    func once() async {
        let editor = editor()
        editor.listen()
        #expect(await until { editor.isListening })
        var shared: URL?
        editor.use { shared = $0 }
        #expect(shared?.lastPathComponent == sound.heard.first)
        #expect(!sound.isPlaying && !editor.isListening)
        #expect(cuts.asked == [Clip(startSec: 724, endSec: 754)])
    }

    @Test("moving an end makes it another clip, and stops the one that plays")
    func moved() async {
        let editor = editor()
        editor.listen()
        #expect(await until { editor.isListening })
        editor.end(at: 760)
        #expect(!sound.isPlaying && !editor.isListening)
        editor.listen()
        #expect(await until { editor.isListening })
        #expect(cuts.asked == [Clip(startSec: 724, endSec: 754), Clip(startSec: 724, endSec: 760)])
        sound.onEnd()
        #expect(!editor.isListening)
    }

    @Test("the ends stay near the moment")
    func near() {
        let clip = editor()
        clip.start(at: 0)
        #expect(clip.clip == Clip(startSec: 604, endSec: 724))
        clip.end(at: 5000)
        #expect(clip.clip == Clip(startSec: 784, endSec: 904))
        #expect(editor(moment: 30).reach == 0...180)
        #expect(editor(moment: 2640).reach == 2490...2640)
        #expect(editor(moment: 5, duration: 20).reach == 0...20)
    }

    @Test("one that cannot be made says so, and can be tried again")
    func failure() async {
        let editor = editor()
        cuts.fails = true
        editor.listen()
        #expect(await until { editor.hasFailed })
        #expect(!editor.isMaking)
        cuts.fails = false
        editor.listen()
        #expect(await until { editor.isListening })
        #expect(!editor.hasFailed)
    }

    @Test("a clip that was moved on from is not played when it is done after all")
    func late() async {
        let editor = editor()
        cuts.isSlow = true
        editor.listen()
        #expect(await until { cuts.waits != nil })
        #expect(editor.isMaking)
        editor.start(at: 730)
        #expect(!editor.isMaking)
        cuts.waits?.resume()
        try? await Task.sleep(for: .milliseconds(50))
        #expect(sound.heard.isEmpty)
    }
}
