import Foundation
import SonicLibrary
import SonicModel
import Testing

@testable import SonicPlayback

/// What the player does about a place another device left an episode at. Sync
/// writes it to the library while the episode sits here, paused; the player's
/// own, older place must never be written back over it.
@Suite("The player and synced progress")
@MainActor
struct SyncedPlaceTests {
    /// Another device's progress, as sync writes it to the library.
    private func arrives(_ rig: Rig, _ guid: String, at seconds: Int64, played: Bool = false) async throws {
        rig.clock.advance(seconds: 60)
        try await rig.library.saveProgress(
            Rig.ref(guid), positionSec: seconds, durationSec: 2700, played: played)
    }

    /// A player as Sonic opens: episode a, last left at 600 s, back in it, paused.
    private func reopened() async throws -> (rig: Rig, player: Player, engine: FakeEngine) {
        let rig = try await Rig()
        try await rig.library.saveProgress(Rig.ref("a"), positionSec: 600, durationSec: 2700, played: false)
        rig.defaults.set([Rig.showID, "a"], forKey: "playback.lastEpisode")
        let engine = FakeEngine()
        let player = Player(
            library: rig.library, engine: engine, settings: PlaybackSettings(defaults: rig.defaults),
            clock: rig.clock, defaults: rig.defaults)
        await player.restore()
        #expect(player.position == 600)
        return (rig, player, engine)
    }

    @Test("opening and quitting without playing keeps the place another device saved")
    func quitUntouched() async throws {
        let (rig, player, _) = try await reopened()
        try await arrives(rig, "a", at: 1800)
        await player.prepareToQuit()
        #expect(try rig.progress("a")?.positionSec == 1800)
    }

    @Test("an episode finished here stays played when Sonic is opened and quit again")
    func quitAfterPlayed() async throws {
        let (rig, player, _) = try await reopened()
        try await arrives(rig, "a", at: 0, played: true)
        await player.prepareToQuit()
        #expect(try rig.progress("a")?.played == true)
    }

    @Test("starting another episode does not write the untouched one's old place back")
    func replaceUntouched() async throws {
        let (rig, player, _) = try await reopened()
        try await arrives(rig, "a", at: 1800)
        await player.play(Rig.ref("b"))
        await player.flush()
        #expect(try rig.progress("a")?.positionSec == 1800)
    }

    @Test("a paused episode moves to the place another device left it at, and plays from there")
    func catchUp() async throws {
        let (rig, player, engine) = try await reopened()
        try await arrives(rig, "a", at: 1800)
        let stamped = try rig.progress("a")?.changedAt
        await player.catchUpWithLibrary()

        #expect(player.position == 1800)
        #expect(engine.calls.last == .seek(1800))
        player.resume()
        #expect(engine.calls.last == .play(rate: 1))
        await player.flush()
        // Moving there is not a change of ours: nothing new to sync.
        #expect(try rig.progress("a")?.changedAt == stamped)
    }

    @Test("an episode finished on another device stays finished here, and plays again from the start")
    func finishedElsewhere() async throws {
        let (rig, player, engine) = try await reopened()
        try await arrives(rig, "a", at: 0, played: true)
        await player.catchUpWithLibrary()
        #expect(player.position == 0)
        #expect(engine.calls.last == .seek(0))
        await player.prepareToQuit()
        #expect(try rig.progress("a")?.played == true)
    }

    @Test("an episode playing here is left alone, as is one whose place did not change")
    func leftAlone() async throws {
        let (rig, player, engine) = try await reopened()
        engine.clearCalls()
        await player.catchUpWithLibrary()
        #expect(engine.calls.isEmpty)

        player.resume()
        engine.soundStarts()
        try await arrives(rig, "a", at: 1800)
        engine.clearCalls()
        await player.catchUpWithLibrary()
        #expect(engine.calls.isEmpty)
        #expect(player.position == 600)
    }
}
