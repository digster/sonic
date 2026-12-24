import Foundation
import SonicLibrary
import SonicModel
import SwiftData
import Testing

@testable import SonicPlayback

/// The player's rules over a real in-memory library and a fake engine.
@Suite("Player")
@MainActor
struct PlayerTests {
    @Test("an episode played again at once goes on where it was left, however slow the save is")
    func playedAgainAtOnce() async throws {
        let rig = try await Rig()
        await rig.player.play(Rig.ref("a"))
        await rig.player.flush()
        rig.clock.slowWrites(by: .milliseconds(50))
        rig.player.seek(to: 500)
        rig.player.close()
        await rig.player.play(Rig.ref("a"))
        #expect(rig.player.position == 500)
    }

    @Test("playing loads the episode at its saved place, plays at the chosen speed and leaves Up Next")
    func play() async throws {
        let rig = try await Rig()
        try await rig.library.saveProgress(Rig.ref("a"), positionSec: 600, durationSec: 2700, played: false)
        try await rig.library.playLast(Rig.ref("a"))
        try await rig.library.playLast(Rig.ref("b"))
        rig.player.setSpeed(1.5)

        await rig.player.play(Rig.ref("a"))
        await rig.settle()

        #expect(rig.engine.calls.contains(.load(Rig.audio("a"), startAt: 600)))
        #expect(rig.engine.calls.last == .play(rate: 1.5))
        #expect(rig.player.episode?.ref == Rig.ref("a"))
        #expect(rig.player.isPlaying)
        #expect(rig.player.position == 600)
        #expect(rig.player.duration == 2700)
        #expect(await rig.library.upNext() == [Rig.ref("b")])
    }

    @Test("the volume is Sonic's own, holds for every episode, and is kept")
    func volume() async throws {
        let rig = try await Rig()
        #expect(rig.player.settings.volume == 1 && rig.engine.volume == 1)
        rig.player.setVolume(0.5)
        #expect(rig.engine.volume == 0.25)  // about half as loud
        await rig.player.play(Rig.ref("a"))
        #expect(rig.engine.volume == 0.25)
        rig.player.setMuted(true)
        rig.player.pause()
        rig.player.resume()
        #expect(rig.engine.volume == 0 && rig.player.settings.volume == 0.5)
        rig.player.setVolume(0.6)
        #expect(!rig.player.isMuted && abs(rig.engine.volume - 0.36) < 0.001)
        rig.player.setVolume(7)
        #expect(rig.player.settings.volume == 1)
        rig.player.setVolume(.nan)
        #expect(rig.player.settings.volume == 1)
        rig.player.setVolume(0.3)
        #expect(PlaybackSettings(defaults: rig.defaults).volume == 0.3)
    }

    @Test("the sleep timer fades from the volume that was chosen, and gives it back")
    func fadeFromVolume() async throws {
        let rig = try await Rig()
        rig.player.setVolume(0.5)
        await rig.player.play(Rig.ref("a"))
        rig.engine.soundStarts()
        rig.player.setSleep(.minutes(15))
        rig.clock.advance(seconds: 15 * 60 - 5)
        rig.engine.send(.time(895))
        #expect(rig.engine.volume == 0.125)
        // Louder in the middle of it: still fading.
        rig.player.setVolume(1)
        #expect(rig.engine.volume == 0.5)
        rig.player.setSleep(nil)
        #expect(rig.engine.volume == 1)
    }

    @Test("a list plays through: its first now, the rest ahead of what was queued")
    func playThrough() async throws {
        let rig = try await Rig()
        try await rig.library.playLast(Rig.ref("a"))
        try await rig.library.playLast(Rig.ref("c"))

        await rig.player.play(through: [Rig.ref("b"), Rig.ref("c")])
        await rig.settle()
        #expect(rig.player.episode?.ref == Rig.ref("b"))
        #expect(rig.player.isPlaying)
        #expect(await rig.library.upNext() == [Rig.ref("c"), Rig.ref("a")])

        // The end of one starts the next.
        rig.engine.send(.ended)
        await rig.settle()
        #expect(rig.player.episode?.ref == Rig.ref("c"))
        #expect(await rig.library.upNext() == [Rig.ref("a")])
    }

    @Test("a list whose first episode cannot play queues nothing; an empty one does nothing")
    func playThroughRefused() async throws {
        let rig = try await Rig()
        await rig.player.play(through: [])
        #expect(rig.player.episode == nil)
        await rig.player.play(through: [Rig.ref("gone"), Rig.ref("a")])
        await rig.settle()
        #expect(rig.player.episode == nil)
        #expect(rig.player.problem != nil)
        #expect(await rig.library.upNext().isEmpty)
    }

    @Test("a show's own speed wins over the last one chosen")
    func showSpeed() async throws {
        let rig = try await Rig()
        let showID = Rig.showID
        try rig.write { context in
            let show = try context.fetch(FetchDescriptor<Show>(predicate: #Predicate { $0.showID == showID })).first
            show?.playbackSpeed = 1.2
        }
        await rig.player.play(Rig.ref("a"))
        #expect(rig.engine.calls.last == .play(rate: 1.2))
        #expect(rig.player.speed == 1.2)
        #expect(rig.player.settings.speed == 1)
    }

    @Test("pausing saves the place and records the stretch; playing saves every 15 seconds")
    func pauseAndTicks() async throws {
        let rig = try await Rig()
        await rig.player.play(Rig.ref("a"))
        rig.engine.soundStarts()

        rig.clock.advance(seconds: 10)
        rig.engine.send(.time(10))
        await rig.settle()
        #expect(try rig.progress("a") == nil)

        rig.clock.advance(seconds: 6)
        rig.engine.send(.time(16))
        await rig.settle()
        #expect(try rig.progress("a")?.positionSec == 16)

        rig.clock.advance(seconds: 4)
        rig.engine.currentTime = 20.5
        rig.player.pause()
        rig.engine.soundStops()
        await rig.settle()

        #expect(rig.engine.calls.last == .pause)
        #expect(!rig.player.isPlaying)
        let progress = try #require(try rig.progress("a"))
        #expect(progress.positionSec == 20)
        #expect(!progress.played)
        let history = try rig.history()
        #expect(history.count == 1)
        #expect(history.first?.listenedSec == 20)
        #expect(history.first?.completed == false)
        #expect(history.first?.startedAt == TestClock.start.millisecondsSinceEpoch)
    }

    @Test("a seek while paused is saved at once")
    func seekWhilePaused() async throws {
        let rig = try await Rig()
        await rig.player.play(Rig.ref("a"))
        rig.player.pause()
        rig.player.seek(to: 1234.6)
        await rig.settle()
        #expect(rig.engine.calls.last == .seek(1234.6))
        #expect(try rig.progress("a")?.positionSec == 1234)
    }

    @Test("skips use the lengths in Settings and stay within the episode")
    func skips() async throws {
        let rig = try await Rig()
        rig.player.settings.setSkipForward(45)
        rig.player.settings.setSkipBack(10)
        await rig.player.play(Rig.ref("a"))
        rig.engine.currentTime = 100
        rig.player.skipForward()
        #expect(rig.engine.calls.last == .seek(145))
        rig.player.skipBack()
        #expect(rig.engine.calls.last == .seek(135))
        rig.engine.currentTime = 4
        rig.player.skipBack()
        #expect(rig.engine.calls.last == .seek(0))
        rig.engine.currentTime = 2690
        rig.player.skipForward()
        #expect(rig.engine.calls.last == .seek(2700))
    }

    @Test("at the end the episode is played and Up Next's first playable episode starts")
    func continuousPlay() async throws {
        let rig = try await Rig()
        try await rig.library.playLast(Rig.ref("gone"))
        try await rig.library.playLast(Rig.ref("c"))
        await rig.player.play(Rig.ref("a"))
        rig.engine.soundStarts()
        rig.clock.advance(seconds: 30)
        rig.engine.currentTime = 2700
        rig.engine.soundStops()  // the engine stops at the end before saying so
        rig.engine.send(.ended)
        await rig.settle()

        let played = try #require(try rig.progress("a"))
        #expect(played.played)
        #expect(played.positionSec == 0)
        #expect(try rig.history().first?.completed == true)
        #expect(rig.player.episode?.ref == Rig.ref("c"))
        #expect(rig.engine.calls.last == .play(rate: 1))
        #expect(await rig.library.upNext().isEmpty)
    }

    @Test("the sleep timer set for the end of the episode stops continuous play")
    func sleepAtEnd() async throws {
        let rig = try await Rig()
        try await rig.library.playLast(Rig.ref("c"))
        await rig.player.play(Rig.ref("a"))
        rig.player.setSleep(.endOfEpisode)
        rig.engine.send(.ended)
        await rig.settle()

        #expect(rig.player.episode?.ref == Rig.ref("a"))
        #expect(!rig.player.isPlaying)
        #expect(rig.player.sleepTimer == nil)
        #expect(await rig.library.upNext() == [Rig.ref("c")])
    }

    @Test("pressing play after the end starts the episode again")
    func replayAfterEnd() async throws {
        let rig = try await Rig()
        await rig.player.play(Rig.ref("a"))
        rig.engine.send(.ended)
        await rig.settle()
        rig.engine.clearCalls()
        rig.player.resume()
        #expect(rig.engine.calls == [.seek(0), .play(rate: 1)])
    }

    @Test("a minutes timer fades the last 10 seconds, then pauses and turns itself off")
    func sleepMinutes() async throws {
        let rig = try await Rig()
        await rig.player.play(Rig.ref("a"))
        rig.engine.soundStarts()
        rig.player.setSleep(.minutes(5))

        rig.clock.advance(seconds: 295)
        rig.engine.send(.time(295))
        #expect(rig.engine.volume == 0.5)
        rig.clock.advance(seconds: 5)
        rig.engine.send(.time(300))
        #expect(rig.engine.calls.last == .pause)
        #expect(!rig.player.isPlaying)
        #expect(rig.player.sleepTimer == nil)
        #expect(rig.engine.volume == 1)
    }

    @Test("a timer that ran out while paused is cleared when playing again")
    func sleepRanOutWhilePaused() async throws {
        let rig = try await Rig()
        await rig.player.play(Rig.ref("a"))
        rig.player.setSleep(.minutes(5))
        rig.player.pause()
        rig.clock.advance(seconds: 600)
        rig.player.resume()
        #expect(rig.player.sleepTimer == nil)
        #expect(rig.engine.calls.last == .play(rate: 1))
    }

    @Test("a download whose file has gone streams from the same place")
    func missingDownload() async throws {
        let folderURL = FileManager.default.temporaryDirectory.appending(path: "sonic-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folderURL) }
        let folder = DownloadFolder(url: folderURL)
        try folder.create()
        let rig = try await Rig(downloadFolder: folder)
        try rig.write { context in
            context.insert(
                Download(
                    showID: Rig.showID, episodeGuid: "a", url: Rig.audio("a").absoluteString, fileName: "a.mp3",
                    state: DownloadState.done.rawValue, requestedAt: 0, automatic: false))
        }
        try Data([0]).write(to: folder.file(named: "a.mp3"))

        await rig.player.play(Rig.ref("a"))
        #expect(rig.engine.calls.first == .load(folder.file(named: "a.mp3"), startAt: 0))
        try FileManager.default.removeItem(at: folder.file(named: "a.mp3"))
        rig.engine.soundStarts()
        rig.engine.send(.time(42))
        rig.engine.send(.failed("no such file", isFileMissing: true))
        await rig.settle()

        #expect(rig.engine.calls.suffix(2) == [.load(Rig.audio("a"), startAt: 42), .play(rate: 1)])
        #expect(rig.player.episode?.isDownloaded == false)
        #expect(rig.player.problem == nil)
    }

    @Test("an episode that cannot play says so")
    func failure() async throws {
        let rig = try await Rig()
        await rig.player.play(Rig.ref("zz"))
        #expect(rig.player.problem == "This episode has no audio to play.")
        #expect(rig.engine.calls.isEmpty)

        await rig.player.play(Rig.ref("a"))
        #expect(rig.player.problem == nil)
        rig.engine.send(.failed("offline", isFileMissing: false))
        #expect(rig.player.problem != nil)
        #expect(!rig.player.isPlaying)
    }

    @Test("playing the episode already in the player resumes it, at a timestamp when given")
    func playSameEpisode() async throws {
        let rig = try await Rig()
        await rig.player.play(Rig.ref("a"))
        rig.player.pause()
        rig.engine.clearCalls()
        await rig.player.play(Rig.ref("a"), startAt: 754)
        #expect(rig.engine.calls == [.seek(754), .play(rate: 1)])
    }

    @Test("starting another episode saves where the first one was")
    func replace() async throws {
        let rig = try await Rig()
        await rig.player.play(Rig.ref("a"))
        rig.engine.soundStarts()
        rig.clock.advance(seconds: 12)
        rig.engine.currentTime = 312
        await rig.player.play(Rig.ref("b"))
        await rig.settle()
        #expect(try rig.progress("a")?.positionSec == 312)
        #expect(try rig.history().map(\.episodeGuid) == ["a"])
        #expect(rig.player.episode?.ref == Rig.ref("b"))
    }

    @Test("the episode played last comes back paused")
    func restore() async throws {
        let rig = try await Rig()
        try await rig.library.saveProgress(Rig.ref("b"), positionSec: 90, durationSec: 2700, played: false)
        await rig.player.play(Rig.ref("b"))

        let again = Player(
            library: rig.library, engine: FakeEngine(), settings: PlaybackSettings(defaults: rig.defaults),
            clock: rig.clock, defaults: rig.defaults)
        await again.restore()
        #expect(again.episode?.ref == Rig.ref("b"))
        #expect(!again.isPlaying)
        #expect(again.position == 90)
    }

    @Test("quitting saves the place and waits for the write")
    func quit() async throws {
        let rig = try await Rig()
        await rig.player.play(Rig.ref("a"))
        rig.engine.soundStarts()
        rig.engine.currentTime = 77
        await rig.player.prepareToQuit()
        #expect(try rig.progress("a")?.positionSec == 77)
        // Quiet from then on: quitting may wait a moment for sync.
        #expect(rig.engine.calls.last == .pause)
        #expect(!rig.player.isPlaying)
    }

    @Test("the end is reported once the episode is saved as played")
    func finishedHook() async throws {
        let rig = try await Rig()
        var finished: [EpisodeRef] = []
        var playedWhenTold: Bool?
        rig.player.onFinished = { ref in
            finished.append(ref)
            playedWhenTold = (try? rig.progress(ref.guid))?.played
        }
        await rig.player.play(Rig.ref("a"))
        rig.engine.send(.ended)
        await rig.settle()
        #expect(finished == [Rig.ref("a")])
        #expect(playedWhenTold == true)
    }

    @Test("trim silence and voice boost reach the engine at once, and are there the next time")
    func sound() async throws {
        let rig = try await Rig()
        #expect(rig.engine.sound == SoundSettings())
        let both = SoundSettings(trimsSilence: true, boostsVoice: true)
        rig.player.setSound(both)
        #expect(rig.engine.sound == both)
        let again = PlaybackSettings(defaults: rig.defaults)
        #expect(again.sound == both)
        let engine = FakeEngine()
        _ = Player(library: rig.library, engine: engine, settings: again, defaults: rig.defaults)
        #expect(engine.sound == both)
    }
}
