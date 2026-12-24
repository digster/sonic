import AVFoundation
import Foundation
import SonicModel
import SonicWebTestSupport
import SwiftData
import Synchronization
import Testing

@testable import SonicDigest
@testable import SonicLibrary

/// From an episode to its digest in the library, with a recogniser and a model that say
/// what the test wants.
@Suite("Listening to episodes")
@MainActor
struct DigestMakerTests {
    private static let show = "917393e3-1b1e-5cef-ace4-edaa54e1f810"
    private static let heard = Heard(
        lines: said((0..<30).map { "Sentence \($0) of the episode about apples." }), audioMs: 151_000)

    private let library: Library
    private let container: ModelContainer
    private let downloads: DownloadFolder
    private let caches: URL
    private let defaults: UserDefaults

    init() throws {
        container = try ModelContainer.library(.inMemory)
        let root = FileManager.default.temporaryDirectory.appending(path: "sonic-digest-\(UUID().uuidString)")
        downloads = DownloadFolder(url: root.appending(path: "downloads"))
        try downloads.create()
        caches = root.appending(path: "listening")
        library = Library(container: container, downloadFolder: downloads)
        defaults = try #require(UserDefaults(suiteName: "sonic-digest-\(UUID().uuidString)"))
    }

    /// An episode in the library; `isDownloaded` puts a file in the folder.
    private func add(_ guid: String, isDownloaded: Bool, at host: URL? = nil, played: Bool = false) throws -> EpisodeRef
    {
        let context = ModelContext(container)
        let episode = Episode(showID: Self.show, guid: guid, firstSeenAt: 1, publishedAt: 1)
        episode.title = "Lost apples"
        episode.enclosureURL = (host ?? URL(string: "https://media.example.com")!).appending(path: guid).absoluteString
        context.insert(episode)
        if isDownloaded {
            let name = "\(guid).mp3"
            try Data("sound".utf8).write(to: downloads.file(named: name))
            context.insert(
                Download(
                    showID: Self.show, episodeGuid: guid, url: episode.enclosureURL!, fileName: name,
                    state: DownloadState.done.rawValue, requestedAt: 1, automatic: false))
        }
        if played {
            context.insert(
                ListeningProgress(showID: Self.show, episodeGuid: guid, positionSec: 0, played: true, changedAt: 1))
        }
        try context.save()
        return EpisodeRef(showID: Self.show, guid: guid)
    }

    private func maker(_ speech: ScriptedSpeech, _ model: ScriptedModel? = nil) -> DigestMaker {
        let answers = ScriptedModel { instructions, _ in
            Question(instructions) == .summary ? "It is about apples.\n\n- Eleven are left." : "Apples."
        }
        return DigestMaker(
            library: library, speech: speech, model: model ?? answers, defaults: defaults,
            configuration: HandlerURLProtocol.configuration(), folder: caches)
    }

    @Test("a downloaded episode is heard from its file, and its digest and transcript are kept")
    func downloaded() async throws {
        let ref = try add("a", isDownloaded: true)
        let files = Mutex<[String]>([])
        let maker = maker(
            ScriptedSpeech(heard: Self.heard) { file in files.withLock { $0.append(file.lastPathComponent) } })
        var made: [EpisodeRef] = []
        maker.onMade = { made.append($0) }
        maker.make(ref)
        #expect(maker.stages[ref] == .waiting)
        await maker.idle()
        #expect(files.withLock { $0 } == ["a.mp3"])
        #expect(made == [ref])
        #expect(maker.stages.isEmpty && maker.problems.isEmpty)
        let digest = try #require(await library.digest(of: ref))
        #expect(digest.summary == "It is about apples." && digest.points == ["Eleven are left."])
        #expect(digest.audioMs == 151_000 && digest.hasTranscript)
        guard case .found(let paragraphs) = await library.transcript(of: ref) else {
            Issue.record("no transcript")
            return
        }
        #expect(paragraphs.first?.startMs == 0)
        #expect(paragraphs.count < Self.heard.lines.count)  // put together for reading
    }

    @Test("one that is not downloaded is fetched, and does not stay")
    func streamed() async throws {
        let host = HandlerURLProtocol.serve { _ in
            FakeAnswer(headers: ["Content-Type": "audio/mpeg"], body: Array("sound".utf8))
        }
        let ref = try add("b", isDownloaded: false, at: host)
        let sounds = Mutex<[String]>([])
        let maker = maker(
            ScriptedSpeech(heard: Self.heard) { file in
                let sound = try String(contentsOf: file, encoding: .utf8)
                sounds.withLock { $0.append(sound) }
            })
        maker.make(ref)
        await maker.idle()
        #expect(sounds.withLock { $0 } == ["sound"])
        #expect(await library.digest(of: ref) != nil)
        #expect(try FileManager.default.contentsOfDirectory(atPath: caches.path()).isEmpty)
    }

    @Test("why it did not work is said, until it is asked for again")
    func failure() async throws {
        let ref = try add("a", isDownloaded: true)
        let broken = maker(ScriptedSpeech(failure: DigestProblem("macOS cannot write down this.")))
        broken.make(ref)
        await broken.idle()
        #expect(broken.problems[ref] == "macOS cannot write down this.")
        #expect(broken.stages.isEmpty)
        #expect(await library.digest(of: ref) == nil)
        broken.make(ref)
        #expect(broken.problems[ref] == nil)
        await broken.idle()

        let host = HandlerURLProtocol.serve { _ in FakeAnswer(headers: ["Content-Type": "text/html"], body: []) }
        let paid = try add("c", isDownloaded: false, at: host)
        let silent = maker(ScriptedSpeech())
        silent.make(paid)
        silent.make(ref)
        await silent.idle()
        #expect(silent.problems[paid] == "The episode’s audio could not be fetched.")
        #expect(silent.problems[ref] == "Nobody speaks in this episode.")
    }

    @Test("without a language model there is still a transcript")
    func transcriptOnly() async throws {
        let ref = try add("a", isDownloaded: true)
        let model = ScriptedModel(problem: "Apple Intelligence is turned off.")
        let maker = maker(ScriptedSpeech(heard: Self.heard), model)
        maker.make(ref)
        await maker.idle()
        let digest = try #require(await library.digest(of: ref))
        #expect(digest.summary == nil && digest.chapters.isEmpty && digest.hasTranscript)
        #expect(model.questions.isEmpty)
    }

    @Test("by itself it listens to downloads only when that is on, and to none played or heard")
    func automatic() async throws {
        let waiting = try add("a", isDownloaded: true)
        let played = try add("b", isDownloaded: true, played: true)
        let stream = try add("c", isDownloaded: false)
        let maker = maker(ScriptedSpeech(heard: Self.heard))
        await maker.catchUp()
        await maker.downloaded(waiting)
        #expect(maker.stages.isEmpty)

        await maker.setAutomatic(true)
        await maker.idle()
        #expect(await library.digest(of: waiting) != nil)
        #expect(await library.digest(of: played) == nil)
        #expect(await library.digest(of: stream) == nil)
        await maker.downloaded(waiting)
        #expect(maker.stages.isEmpty)  // heard already
        let new = try add("d", isDownloaded: true)
        await maker.downloaded(new)
        await maker.idle()
        #expect(await library.digest(of: new) != nil)
        // The choice is kept.
        #expect(self.maker(ScriptedSpeech()).isAutomatic)
    }

    @Test("an episode somebody asks for goes before those that only wait")
    func order() async throws {
        for guid in ["a", "b", "c", "d"] { _ = try add(guid, isDownloaded: true) }
        let order = Mutex<[String]>([])
        let (gate, open) = AsyncStream.makeStream(of: Void.self)
        let maker = maker(
            ScriptedSpeech(heard: Self.heard) { file in
                let isFirst = order.withLock { order in
                    order.append(file.deletingPathExtension().lastPathComponent)
                    return order.count == 1
                }
                if isFirst { for await _ in gate { break } }
            })
        await maker.setAutomatic(true)
        while order.withLock({ $0.isEmpty }) { await Task.yield() }  // one is in hand
        // The last of those that wait, whichever that is.
        let waiting = await library.downloadsWithoutDigest().filter { maker.stages[$0] == .waiting }
        let last = try #require(waiting.last)
        maker.make(last)
        open.yield()
        await maker.idle()
        #expect(order.withLock { $0 }.count == 4)
        #expect(order.withLock { $0 }[1] == last.guid)
    }

    @Test("given up, it leaves nothing behind")
    func cancelled() async throws {
        let ref = try add("a", isDownloaded: true)
        let (started, start) = AsyncStream.makeStream(of: Void.self)
        let maker = maker(
            ScriptedSpeech(heard: Self.heard) { _ in
                start.yield()
                try await Task.sleep(for: .seconds(60))
            })
        maker.make(ref)
        for await _ in started { break }
        maker.cancel(ref)
        await maker.idle()
        #expect(maker.stages.isEmpty && maker.problems.isEmpty)
        #expect(await library.digest(of: ref) == nil)
    }

    @Test("an episode's sound is read to its end, as the recogniser wants it")
    @available(macOS 26, *)
    func sound() async throws {
        let file = caches.deletingLastPathComponent().appending(path: "tone.m4a")
        do {
            let settings: [String: Any] = [
                AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44_100.0, AVNumberOfChannelsKey: 2,
            ]
            let writer = try AVAudioFile(forWriting: file, settings: settings)
            let buffer = try #require(AVAudioPCMBuffer(pcmFormat: writer.processingFormat, frameCapacity: 10 * 44_100))
            buffer.frameLength = buffer.frameCapacity
            try writer.write(from: buffer)
        }
        let format = try #require(
            AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16_000, channels: 1, interleaved: true))
        let sound = try await EpisodeSound(AVURLAsset(url: file), as: format)
        var seconds = 0.0
        while let piece = try await sound.next() {
            #expect(abs((piece.bufferStartTime?.seconds ?? -1) - seconds) < 0.05)
            seconds += Double(piece.buffer.frameLength) / 16_000
        }
        #expect(abs(seconds - 10) < 0.1)
    }
}
