import CoreGraphics
import MediaPlayer
import SonicModel
import Testing

@testable import SonicPlayback

/// Now Playing shows what the player holds, and lets go when it empties.
@Suite("Now Playing")
@MainActor
struct NowPlayingTests {
    @Test("the episode, its show, its length, the place and the rate are shown, and cleared on close")
    func shown() async throws {
        let rig = try await Rig()
        let nowPlaying = NowPlaying(player: rig.player) { _ in nil }
        nowPlaying.start()
        let center = MPNowPlayingInfoCenter.default()

        await rig.player.play(Rig.ref("a"))
        rig.engine.soundStarts()
        try await waitFor { center.playbackState == .playing }
        let info = try #require(center.nowPlayingInfo)
        #expect(info[MPMediaItemPropertyTitle] as? String == "Episode a")
        #expect(info[MPMediaItemPropertyAlbumTitle] as? String == "Copper Hour")
        #expect(info[MPMediaItemPropertyPlaybackDuration] as? Double == 2700)
        #expect(info[MPNowPlayingInfoPropertyPlaybackRate] as? Double == 1)

        rig.player.pause()
        rig.engine.soundStops()
        try await waitFor { center.playbackState == .paused }
        #expect(center.nowPlayingInfo?[MPNowPlayingInfoPropertyPlaybackRate] as? Double == 0)

        rig.player.seek(to: 600)
        try await waitFor { center.nowPlayingInfo?[MPNowPlayingInfoPropertyElapsedPlaybackTime] as? Double == 600 }

        rig.player.close()
        try await waitFor { center.nowPlayingInfo == nil }
        #expect(center.playbackState == .stopped)
    }

    /// Waits up to two seconds for `condition`, which the observation updates
    /// on the main actor's next turns.
    private func waitFor(_ condition: () -> Bool) async throws {
        for _ in 0..<100 where !condition() {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(condition())
    }
}
