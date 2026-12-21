import Foundation
import SonicLibrary
import SonicModel
import Testing

@testable import SonicPlayback

/// Chapters: the navigation rules and the publisher's file (the phone's
/// `ChaptersTest` and `ChapterCodecTest`), the cache, and the player's use of them.
@Suite("Chapters")
@MainActor
struct ChapterTests {
    let three = [
        Chapter(startMs: 0, title: "One"), Chapter(startMs: 60_000, title: "Two"),
        Chapter(startMs: 300_000, title: "Three"),
    ]

    // MARK: - Rules

    @Test("the chapter playing, where it ends, and next")
    func navigation() {
        #expect(Chapters.index(in: three, at: 0) == 0)
        #expect(Chapters.index(in: three, at: 59_999) == 0)
        #expect(Chapters.index(in: three, at: 60_000) == 1)
        #expect(Chapters.index(in: [Chapter(startMs: 5_000, title: nil)], at: 1_000) == nil)
        #expect(Chapters.end(of: 1, in: three, durationMs: 900_000) == 300_000)
        #expect(Chapters.end(of: 2, in: three, durationMs: 900_000) == 900_000)
        #expect(Chapters.nextStart(in: three, after: 61_000) == 300_000)
        #expect(Chapters.nextStart(in: three, after: 400_000) == nil)
    }

    @Test("previous restarts the chapter, or goes to the one before within 3 seconds of its start")
    func previous() {
        #expect(Chapters.previousStart(in: three, from: 90_000) == 60_000)
        #expect(Chapters.previousStart(in: three, from: 62_000) == 0)
        #expect(Chapters.previousStart(in: three, from: 63_001) == 60_000)
        #expect(Chapters.previousStart(in: three, from: 1_000) == 0)
    }

    @Test("a publisher's list is sorted, one chapter per start, none before zero")
    func tidy() {
        let messy = [
            Chapter(startMs: 60_000, title: "Two"), Chapter(startMs: -5, title: "Before"),
            Chapter(startMs: 2_000, title: "One"), Chapter(startMs: 60_000, title: "Two again"),
        ]
        #expect(Chapters.tidy(messy).map(\.title) == ["One", "Two"])
    }

    // MARK: - The publisher's file

    @Test("a podcast:chapters file is read: fractions, toc false left out, web links only")
    func parse() {
        let file = """
            \u{FEFF}{"version": "1.2.0", "chapters": [
              {"startTime": 12.3456, "title": " Intro ", "img": "https://example.com/a.jpg"},
              {"startTime": 0, "title": "Cold open", "url": "javascript:alert(1)"},
              {"startTime": 30, "title": "Art only", "toc": false},
              {"startTime": true, "title": "Not a time"},
              {"title": "No time"},
              {"startTime": 90, "url": "HTTPS://example.com/x"}
            ]}
            """
        let chapters = ChapterCodec.parsePodcastChapters(Data(file.utf8))
        #expect(
            chapters == [
                Chapter(startMs: 0, title: "Cold open"),
                Chapter(startMs: 12_346, title: "Intro", imageURL: "https://example.com/a.jpg"),
                Chapter(startMs: 90_000, title: nil, url: "HTTPS://example.com/x"),
            ])
        #expect(ChapterCodec.parsePodcastChapters(Data("<html>".utf8)).isEmpty)
        #expect(ChapterCodec.parsePodcastChapters(Data("{\"chapters\": 3}".utf8)).isEmpty)
    }

    @Test("the cache's encoding reads back what it wrote")
    func roundTrip() {
        let chapters = three + [Chapter(startMs: 1, title: nil, url: "https://e.com", imageURL: "https://e.com/i")]
        #expect(ChapterCodec.decode(ChapterCodec.encode(chapters)) == chapters)
        #expect(ChapterCodec.decode("nonsense").isEmpty)
    }

    // MARK: - The cache

    @Test("the chapters file is fetched once; a file without chapters is fetched again after a day")
    func fetchOnce() async throws {
        let rig = try await Rig()
        let ref = Rig.ref("a")
        #expect(await rig.library.ensureChapters(of: ref, from: Rig.chaptersURL).isEmpty)
        #expect(await rig.library.ensureChapters(of: ref, from: Rig.chaptersURL).isEmpty)
        #expect(rig.routes.requests(to: Rig.chaptersURL) == 1)

        rig.routes.serve(Rig.chaptersURL, Rig.chaptersFile())
        rig.clock.advance(seconds: 86_401)
        #expect(await rig.library.ensureChapters(of: ref, from: Rig.chaptersURL).count == 3)
        #expect(await rig.library.ensureChapters(of: ref, from: Rig.chaptersURL).count == 3)
        #expect(rig.routes.requests(to: Rig.chaptersURL) == 2)
        #expect(await rig.library.chapters(of: ref).map(\.title) == ["Cold open", "Why bridges hum", "Letters"])
    }

    @Test("chapters inside the audio are kept, unless the publisher's file has some")
    func embedded() async throws {
        let rig = try await Rig()
        let a = Rig.ref("a")
        let b = Rig.ref("b")
        let inside = [Chapter(startMs: 0, title: "Inside one"), Chapter(startMs: 10_000, title: "Inside two")]

        await rig.library.saveEmbeddedChapters(inside, of: b)
        #expect(await rig.library.chapters(of: b) == inside)

        rig.routes.serve(Rig.chaptersURL, Rig.chaptersFile())
        _ = await rig.library.ensureChapters(of: a, from: Rig.chaptersURL)
        await rig.library.saveEmbeddedChapters(inside, of: a)
        #expect(await rig.library.chapters(of: a).count == 3)
    }

    // MARK: - The player

    @Test("the player shows the file's chapters and moves between them")
    func playerChapters() async throws {
        let rig = try await Rig()
        rig.routes.serve(Rig.chaptersURL, Rig.chaptersFile())
        await rig.player.play(Rig.ref("a"))
        await rig.settle()
        #expect(rig.player.chapters.map(\.startMs) == [0, 60_000, 300_500])

        rig.engine.send(.time(70))
        #expect(rig.player.chapterIndex == 1)
        rig.player.nextChapter()
        #expect(rig.engine.calls.last == .seek(300.5))
        rig.engine.currentTime = 301
        rig.player.previousChapter()
        #expect(rig.engine.calls.last == .seek(60))
        rig.engine.currentTime = 2
        rig.player.previousChapter()
        #expect(rig.engine.calls.last == .seek(0))
    }

    @Test("chapters the engine finds in the audio are shown and kept")
    func playerEmbedded() async throws {
        let rig = try await Rig()
        await rig.player.play(Rig.ref("b"))
        rig.engine.send(.chapters([Chapter(startMs: 0, title: "Inside")]))
        await rig.settle()
        #expect(rig.player.chapters.map(\.title) == ["Inside"])
        #expect(await rig.library.chapters(of: Rig.ref("b")).map(\.title) == ["Inside"])
    }

    @Test("an end-of-chapter timer fades and pauses where the chapter ends, even after the next one starts")
    func sleepAtChapterEnd() async throws {
        let rig = try await Rig()
        rig.routes.serve(Rig.chaptersURL, Rig.chaptersFile())
        await rig.player.play(Rig.ref("a"))
        await rig.settle()
        rig.engine.soundStarts()
        rig.engine.send(.time(10))
        rig.player.setSleep(.endOfChapter)

        rig.engine.send(.time(55))
        #expect(rig.engine.volume == 0.5)
        rig.engine.send(.time(60.2))
        #expect(rig.engine.calls.last == .pause)
        #expect(rig.player.sleepTimer == nil)
        #expect(rig.engine.volume == 1)
    }

    @Test("a seek moves the end-of-chapter timer to the new chapter's end")
    func sleepAfterSeek() async throws {
        let rig = try await Rig()
        rig.routes.serve(Rig.chaptersURL, Rig.chaptersFile())
        await rig.player.play(Rig.ref("a"))
        await rig.settle()
        rig.engine.soundStarts()
        rig.player.setSleep(.endOfChapter)
        rig.player.seek(to: 100)
        rig.engine.send(.time(100))
        rig.engine.send(.time(200))
        #expect(rig.player.sleepTimer != nil)
        rig.engine.send(.time(300.6))
        #expect(rig.player.sleepTimer == nil)
        #expect(rig.engine.calls.last == .pause)
    }
}
