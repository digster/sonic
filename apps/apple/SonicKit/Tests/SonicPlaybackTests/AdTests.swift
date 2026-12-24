import Foundation
import SonicLibrary
import SonicModel
import Testing

@testable import SonicPlayback

/// What the player does with a digest: ads marked or skipped, and chapters when the
/// publisher gives none, in audio as long as the one that was listened to.
@Suite("Ads and digests in the player")
@MainActor
struct AdTests {
    private static let ad = EpisodeDigest.Ad(startMs: 130_000, endMs: 171_000)
    private static let digest = EpisodeDigest(
        audioMs: 600_000, chapters: [Chapter(startMs: 0, title: "Hello"), Chapter(startMs: 200_000, title: "Bees")],
        ads: [ad])

    /// The episode "a" with a digest, playing at `start` in audio of `length` seconds.
    private func playing(
        _ digest: EpisodeDigest = AdTests.digest, skips: Bool, length: Double = 600, at start: Double? = 0
    ) async throws -> Rig {
        let rig = try await Rig()
        try await rig.library.saveDigest(digest, transcript: [], of: Rig.ref("a"))
        rig.player.setSkipsAds(skips)
        await rig.player.play(Rig.ref("a"), startAt: start)
        rig.engine.soundStarts()
        rig.engine.send(.duration(length))
        await rig.player.flush()
        rig.engine.clearCalls()
        return rig
    }

    @Test("an ad is marked, and plays unless skipping is on")
    func marked() async throws {
        let rig = try await playing(skips: false)
        #expect(rig.player.ads == [Self.ad])
        rig.engine.send(.time(129))
        #expect(rig.player.ad == nil)
        rig.engine.send(.time(130))
        #expect(rig.player.ad == Self.ad)
        #expect(rig.engine.calls.isEmpty)
        rig.player.skipAd()
        #expect(rig.engine.calls == [.seek(171)])
        #expect(rig.player.skippedAd == nil)  // the person did that
    }

    @Test("with skipping on, playing goes over it, and there is a way back that plays it")
    func skipped() async throws {
        let rig = try await playing(skips: true)
        rig.engine.send(.time(129.8))
        #expect(rig.engine.calls.isEmpty)
        rig.engine.send(.time(130.2))
        #expect(rig.engine.calls == [.seek(171)])
        #expect(rig.player.skippedAd?.from == 130.2)

        rig.player.unskipAd()
        #expect(rig.engine.calls.last == .seek(130.2))
        #expect(rig.player.skippedAd == nil)
        rig.engine.send(.time(131))
        rig.engine.send(.time(170))
        #expect(rig.engine.calls.count == 2)  // it plays to its end
    }

    @Test("the way back goes after a while")
    func wayBackGoes() async throws {
        let rig = try await playing(skips: true)
        rig.engine.send(.time(130.2))
        rig.engine.send(.time(180))
        #expect(rig.player.skippedAd != nil)
        rig.engine.send(.time(181.5))
        #expect(rig.player.skippedAd == nil)
    }

    @Test("a place somebody asks for inside an ad plays")
    func askedFor() async throws {
        let rig = try await playing(skips: true, at: 140)
        rig.engine.send(.time(141))
        #expect(rig.engine.calls.isEmpty)
    }

    @Test("audio of another length has its ads elsewhere: nothing is marked, skipped or divided")
    func otherAudio() async throws {
        let rig = try await playing(skips: true, length: 570)
        #expect(rig.player.ads.isEmpty && rig.player.chapters.isEmpty)
        rig.engine.send(.time(140))
        #expect(rig.engine.calls.isEmpty)
    }

    @Test("until the audio's own length is known, nothing holds")
    func unknownLength() async throws {
        let rig = try await Rig()
        try await rig.library.saveDigest(Self.digest, transcript: [], of: Rig.ref("a"))
        await rig.player.play(Rig.ref("a"))
        await rig.player.flush()
        #expect(rig.player.ads.isEmpty && rig.player.chapters.isEmpty)
        rig.engine.send(.duration(600))
        #expect(rig.player.ads == [Self.ad])
        #expect(rig.player.chapters.count == 2)
    }

    @Test("turning it on inside an ad leaves the ad, and turning it off plays the next")
    func switched() async throws {
        let two = EpisodeDigest(audioMs: 600_000, ads: [Self.ad, .init(startMs: 300_000, endMs: 330_000)])
        let rig = try await playing(two, skips: false)
        rig.engine.send(.time(140))
        rig.player.setSkipsAds(true)
        #expect(rig.engine.calls == [.seek(171)])
        rig.player.setSkipsAds(false)
        rig.engine.send(.time(301))
        #expect(rig.engine.calls.count == 1)
        #expect(PlaybackSettings(defaults: rig.defaults).skipsAds == false)
    }

    @Test("an ad at the end ends the episode, and Up Next goes on")
    func atTheEnd() async throws {
        let rig = try await playing(
            EpisodeDigest(audioMs: 600_000, ads: [.init(startMs: 500_000, endMs: 600_000)]), skips: true)
        try await rig.library.playLast(Rig.ref("b"))
        rig.engine.send(.time(499.5))
        rig.engine.send(.time(500.1))
        await rig.player.flush()
        #expect(try rig.progress("a")?.played == true)
        #expect(rig.player.episode?.ref == Rig.ref("b"))
        #expect(rig.player.ads.isEmpty)  // those were the other's
    }

    @Test("made chapters stand in for the publisher's, and make way for them")
    func chapters() async throws {
        let rig = try await playing(skips: false)
        #expect(rig.player.chapters.map(\.title) == ["Hello", "Bees"])
        rig.engine.send(.chapters([Chapter(startMs: 0, title: "The publisher's")]))
        await rig.player.flush()
        #expect(rig.player.chapters.map(\.title) == ["The publisher's"])
        #expect(rig.player.ads == [Self.ad])
    }

    @Test("a digest made while the episode plays is taken up at once")
    func madeMeanwhile() async throws {
        let rig = try await Rig()
        rig.player.setSkipsAds(true)
        await rig.player.play(Rig.ref("a"))
        rig.engine.soundStarts()
        rig.engine.send(.duration(600))
        await rig.player.flush()
        #expect(rig.player.ads.isEmpty)
        try await rig.library.saveDigest(Self.digest, transcript: [], of: Rig.ref("a"))
        await rig.player.followDigest()
        rig.engine.clearCalls()
        rig.engine.send(.time(131))
        #expect(rig.engine.calls == [.seek(171)])
    }
}
