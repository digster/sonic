import Foundation
import SonicLibrary
import SonicPlayback

extension Player {
    /// A player for the app's tests: the real engine, which plays nothing unless
    /// asked, and settings kept apart from the owner's.
    static func forTests(_ library: Library, defaults: UserDefaults) -> Player {
        Player(
            library: library, engine: AVPlayerEngine(), settings: PlaybackSettings(defaults: defaults),
            defaults: defaults)
    }
}
