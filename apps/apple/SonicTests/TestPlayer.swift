import Foundation
import SonicLibrary
import SonicModel
import SonicPlayback

extension Player {
    /// A player for the app's tests: the real engine, which plays nothing unless
    /// asked, and settings kept apart from the owner's.
    static func forTests(
        _ library: Library, engine: any PlayerEngine = AVPlayerEngine(), defaults: UserDefaults
    ) -> Player {
        Player(library: library, engine: engine, settings: PlaybackSettings(defaults: defaults), defaults: defaults)
    }
}

/// Takes an episode and does nothing with it, so that a test can have one in the
/// player without the network that the real engine would ask for its audio.
@MainActor
final class SilentEngine: PlayerEngine {
    var onEvent: (@MainActor (EngineEvent) -> Void)?
    private(set) var currentTime: Double = 0

    func load(_ episode: PlayableEpisode, startAt: Double) { currentTime = startAt }
    func play(rate: Double) {}
    func pause() {}
    func seek(to seconds: Double) { currentTime = seconds }
    func setRate(_ rate: Double) {}
    func setSound(_ sound: SoundSettings) {}
    func setVolume(_ volume: Float) {}
    func unload() {}
}
