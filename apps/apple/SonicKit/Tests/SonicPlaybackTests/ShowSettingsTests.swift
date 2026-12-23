import Foundation
import SonicLibrary
import SonicModel
import SwiftData
import Testing

@testable import SonicPlayback

/// A show's own speed and skips in the player. The arithmetic of the skips is
/// fixtures/show-skips' (`EpisodeTrimTests`); episodes here last 2,700 seconds.
@Suite("A show's own settings in the player")
@MainActor
struct ShowSettingsTests {
    private func rig(_ settings: ShowSettings) async throws -> Rig {
        let rig = try await Rig()
        try await rig.library.setSettings(of: Rig.showID, settings)
        return rig
    }

    private func show(_ rig: Rig) throws -> ShowSettings {
        try rig.read { ShowSettings(try #require(try $0.fetch(Show.withID(Rig.showID)).first)) }
    }

    @Test("an episode starts after the intro, unless a place was asked for")
    func intro() async throws {
        let rig = try await rig(ShowSettings(skipIntroSec: 30))
        await rig.player.play(Rig.ref("a"))
        #expect(rig.engine.calls.contains(.load(Rig.audio("a"), startAt: 30)))
        #expect(rig.player.position == 30)

        await rig.player.play(Rig.ref("b"), startAt: 5)
        #expect(rig.engine.calls.contains(.load(Rig.audio("b"), startAt: 5)))

        try await rig.library.saveProgress(Rig.ref("c"), positionSec: 600, durationSec: 2700, played: false)
        await rig.player.play(Rig.ref("c"))
        #expect(rig.player.position == 600)
    }

    @Test("reaching the outro finishes the episode and goes on to Up Next")
    func outro() async throws {
        let rig = try await rig(ShowSettings(skipIntroSec: 30, skipOutroSec: 60))
        try await rig.library.playLast(Rig.ref("b"))
        await rig.player.play(Rig.ref("a"))
        rig.engine.soundStarts()
        rig.clock.advance(seconds: 100)
        rig.engine.send(.time(2639.6))
        #expect(rig.player.episode?.ref == Rig.ref("a"))
        rig.engine.send(.time(2640.1))
        await rig.settle()

        #expect(try rig.progress("a")?.played == true)
        #expect(try rig.progress("a")?.positionSec == 0)
        #expect(try rig.history().map(\.completed) == [true])
        #expect(rig.player.episode?.ref == Rig.ref("b"))
        #expect(rig.player.position == 30)  // its own intro
        #expect(rig.player.isPlaying)
    }

    @Test("with nothing up next the outro stops the sound, and Play starts over after the intro")
    func outroAlone() async throws {
        let rig = try await rig(ShowSettings(skipIntroSec: 30, skipOutroSec: 60))
        await rig.player.play(Rig.ref("a"))
        rig.engine.soundStarts()
        rig.engine.send(.time(2639))
        rig.engine.clearCalls()
        rig.engine.send(.time(2640))
        rig.engine.soundStops()
        await rig.settle()
        #expect(rig.engine.calls == [.pause])
        #expect(!rig.player.isPlaying)
        #expect(try rig.progress("a")?.played == true)

        rig.player.resume()
        #expect(rig.engine.calls.contains(.seek(30)))
        #expect(rig.player.isPlaying)
    }

    @Test("jumping into the outro plays to the real end")
    func jumpIntoOutro() async throws {
        let rig = try await rig(ShowSettings(skipOutroSec: 60))
        await rig.player.play(Rig.ref("a"))
        rig.engine.soundStarts()
        rig.engine.send(.time(100))
        rig.player.seek(to: 2650)
        rig.engine.send(.time(2650))
        rig.engine.send(.time(2651))
        #expect(rig.player.isPlaying)
        // Back before it, and it is reached by playing again.
        rig.player.seek(to: 2639)
        rig.engine.send(.time(2640))
        await rig.settle()
        #expect(try rig.progress("a")?.played == true)
    }

    @Test("an episode moved while paused does not end")
    func pausedInOutro() async throws {
        let rig = try await rig(ShowSettings(skipOutroSec: 60))
        await rig.player.play(Rig.ref("a"))
        rig.engine.soundStarts()
        rig.engine.send(.time(2639))
        rig.player.pause()
        rig.engine.send(.time(2641))
        #expect(rig.player.episode?.ref == Rig.ref("a"))
        await rig.settle()
        #expect(try rig.progress("a")?.played != true)
    }

    @Test("sleeping at the episode's end stops at the outro, not after the next episode")
    func sleepAtOutro() async throws {
        let rig = try await rig(ShowSettings(skipOutroSec: 60))
        try await rig.library.playLast(Rig.ref("b"))
        await rig.player.play(Rig.ref("a"))
        rig.engine.soundStarts()
        rig.player.setSleep(.endOfEpisode)
        rig.engine.send(.time(2639))
        rig.engine.send(.time(2640))
        await rig.settle()
        #expect(rig.player.episode?.ref == Rig.ref("a"))
        #expect(rig.player.sleepTimer == nil)
        #expect(await rig.library.upNext() == [Rig.ref("b")])
    }

    @Test("a speed chosen for a show with its own stays with the show")
    func ownSpeed() async throws {
        let rig = try await rig(ShowSettings(playbackSpeed: 1.2, skipIntroSec: 30))
        await rig.player.play(Rig.ref("a"))
        rig.clock.advance(seconds: 60)
        rig.player.setSpeed(1.5)
        await rig.settle()
        #expect(rig.engine.calls.last == .setRate(1.5))
        #expect(rig.player.settings.speed == 1)
        #expect(try show(rig) == ShowSettings(playbackSpeed: 1.5, skipIntroSec: 30))
    }

    @Test("a speed chosen for any other show is the general one, and gives the show none")
    func generalSpeed() async throws {
        let rig = try await rig(ShowSettings())
        await rig.player.play(Rig.ref("a"))
        rig.player.setSpeed(1.5)
        await rig.settle()
        #expect(rig.player.settings.speed == 1.5)
        #expect(try show(rig).playbackSpeed == nil)
    }

    @Test("changed settings reach the episode that is playing")
    func changedWhilePlaying() async throws {
        let rig = try await rig(ShowSettings())
        await rig.player.play(Rig.ref("a"))
        rig.engine.soundStarts()
        rig.engine.send(.time(100))
        try await rig.library.setSettings(of: Rig.showID, ShowSettings(playbackSpeed: 2, skipOutroSec: 60))
        await rig.player.followShowSettings()
        #expect(rig.player.speed == 2)
        #expect(rig.engine.calls.last == .setRate(2))
        #expect(rig.player.position == 100)
        rig.engine.send(.time(2639))
        rig.engine.send(.time(2640))
        await rig.settle()
        #expect(try rig.progress("a")?.played == true)

        // Without one of its own again, the general speed is back.
        await rig.player.play(Rig.ref("b"))
        try await rig.library.setSettings(of: Rig.showID, ShowSettings())
        await rig.player.followShowSettings()
        #expect(rig.player.speed == 1)
    }

    @Test("sync does not move a paused episode for being within the intro")
    func syncWithinIntro() async throws {
        let rig = try await rig(ShowSettings(skipIntroSec: 30))
        await rig.player.play(Rig.ref("a"))
        rig.player.pause()
        rig.player.seek(to: 10)  // to hear the intro after all
        await rig.settle()
        rig.engine.clearCalls()
        await rig.player.catchUpWithLibrary()
        #expect(rig.engine.calls.isEmpty)
        #expect(rig.player.position == 10)
    }

    // MARK: - Chapters to skip

    /// An episode with chapters: Hello, Sponsors from 100 s, The story from 200 s and Letters from 2,200 s.
    private func rig(skipping rules: [String], _ settings: ShowSettings = ShowSettings()) async throws -> Rig {
        var settings = settings
        settings.skipChapters = rules
        let rig = try await rig(settings)
        let chapters = [(0, "Hello"), (100, "Sponsors"), (200, "The story"), (2200, "Letters")]
            .map { #"{"startTime": \#($0), "title": "\#($1)"}"# }.joined(separator: ",")
        rig.routes.serve(Rig.chaptersURL, Array(#"{"version": "1.2.0", "chapters": [\#(chapters)]}"#.utf8))
        await rig.player.play(Rig.ref("a"))
        await rig.settle()
        rig.engine.soundStarts()
        rig.engine.clearCalls()
        return rig
    }

    @Test("a chapter to skip is left out when playing reaches it, each time")
    func skipChapter() async throws {
        let rig = try await rig(skipping: ["sponsors"])
        rig.engine.send(.time(99.9))
        #expect(rig.engine.calls.isEmpty)
        rig.engine.send(.time(100.2))
        #expect(rig.engine.calls == [.seek(200)])
        #expect(rig.player.position == 200)
        rig.player.seek(to: 50)
        rig.engine.clearCalls()
        rig.engine.send(.time(100.1))
        #expect(rig.engine.calls == [.seek(200)])
    }

    @Test("one that was asked for plays to its end")
    func askedForChapter() async throws {
        let rig = try await rig(skipping: ["sponsors"])
        rig.player.seek(to: 100)
        rig.engine.clearCalls()
        for time in [100.4, 150, 199.9, 200.3] { rig.engine.send(.time(time)) }
        #expect(rig.engine.calls.isEmpty)
        #expect(rig.player.isPlaying)
    }

    @Test("a last chapter to skip ends the episode, and Play starts over")
    func skipLastChapter() async throws {
        let rig = try await rig(skipping: ["letters", "hello"])
        rig.player.seek(to: 2199)
        rig.engine.clearCalls()
        rig.engine.send(.time(2200.2))
        rig.engine.soundStops()
        await rig.settle()
        #expect(rig.engine.calls == [.pause])
        #expect(try rig.progress("a")?.played == true)
        rig.player.resume()
        // At the start is a chapter to skip as well.
        #expect(rig.player.position == 100)
    }

    @Test("one that ends in the outro ends the episode too")
    func skipIntoOutro() async throws {
        let rig = try await rig(skipping: ["the story"], ShowSettings(skipOutroSec: 600))
        rig.player.seek(to: 199)
        rig.engine.send(.time(200.1))
        await rig.settle()
        #expect(try rig.progress("a")?.played == true)
    }

    @Test("an episode left inside one goes on after it")
    func startInsideChapter() async throws {
        let rig = try await rig(skipping: [])
        rig.player.seek(to: 150)
        rig.player.close()
        await rig.settle()
        try await rig.library.setSkipChapters(of: Rig.showID, ["Sponsors", "Letters"])
        await rig.player.play(Rig.ref("a"))
        await rig.settle()
        #expect(rig.player.position == 200)

        // Inside the last one it plays on: nothing comes after it.
        rig.player.seek(to: 2300)
        rig.player.close()
        await rig.player.play(Rig.ref("a"))
        await rig.settle()
        for time in [2300.5, 2301] { rig.engine.send(.time(time)) }
        #expect(rig.player.isPlaying)
        #expect(rig.player.position == 2301)
    }

    @Test("rules made while it plays count at once, and sleeping at a chapter's end comes first")
    func rulesWhilePlaying() async throws {
        let rig = try await rig(skipping: [])
        rig.player.setSleep(.endOfChapter)
        try await rig.library.setSkipChapters(of: Rig.showID, ["Sponsors"])
        await rig.player.followShowSettings()
        rig.engine.send(.time(99))
        rig.engine.send(.time(100.1))
        #expect(!rig.player.isPlaying)
        #expect(rig.player.position < 101)
        rig.player.resume()
        #expect(rig.player.position == 200)
    }
}
