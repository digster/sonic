import Foundation
import Observation

/// Playback's settings on this Mac: skip lengths and the listening speed. They
/// live in `UserDefaults` and never sync (a show's own speed does, on the show).
/// The choices are the phone's (Settings, "Playback"; the player's speed dialog).
@MainActor
@Observable
public final class PlaybackSettings {
    /// Skip back choices, in seconds; 15 by default.
    public static let skipBackChoices = [5, 10, 15, 30, 45, 60]
    /// Skip forward choices, in seconds; 30 by default.
    public static let skipForwardChoices = [10, 15, 30, 45, 60, 90]

    public private(set) var skipBackSec: Int
    public private(set) var skipForwardSec: Int
    /// The speed chosen last: it carries over to the next episode unless its
    /// show has a speed of its own.
    public private(set) var speed: Double
    /// Trim silence and voice boost, for every show.
    public private(set) var sound: SoundSettings
    /// Skip the ads that a digest found, in every show.
    public private(set) var skipsAds: Bool
    /// Sonic's own volume, from 0 to 1; the Mac's own is on top of it.
    public private(set) var volume: Double

    private let defaults: UserDefaults

    private enum Key {
        static let skipBack = "playback.skipBackSec"
        static let skipForward = "playback.skipForwardSec"
        static let speed = "playback.speed"
        static let trimSilence = "playback.trimSilence"
        static let voiceBoost = "playback.voiceBoost"
        static let volume = "playback.volume"
        static let skipsAds = "playback.skipsAds"
    }

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let back = defaults.object(forKey: Key.skipBack) as? Int ?? 15
        let forward = defaults.object(forKey: Key.skipForward) as? Int ?? 30
        skipBackSec = Self.skipBackChoices.contains(back) ? back : 15
        skipForwardSec = Self.skipForwardChoices.contains(forward) ? forward : 30
        speed = Speed.clamped(defaults.object(forKey: Key.speed) as? Double ?? 1)
        skipsAds = defaults.bool(forKey: Key.skipsAds)
        volume = min(1, max(0, defaults.object(forKey: Key.volume) as? Double ?? 1))
        sound = SoundSettings(
            trimsSilence: defaults.bool(forKey: Key.trimSilence), boostsVoice: defaults.bool(forKey: Key.voiceBoost))
    }

    public func setSkipBack(_ seconds: Int) {
        guard Self.skipBackChoices.contains(seconds) else { return }
        skipBackSec = seconds
        defaults.set(seconds, forKey: Key.skipBack)
    }

    public func setSkipForward(_ seconds: Int) {
        guard Self.skipForwardChoices.contains(seconds) else { return }
        skipForwardSec = seconds
        defaults.set(seconds, forKey: Key.skipForward)
    }

    func setSound(_ value: SoundSettings) {
        sound = value
        defaults.set(value.trimsSilence, forKey: Key.trimSilence)
        defaults.set(value.boostsVoice, forKey: Key.voiceBoost)
    }

    func setSkipsAds(_ value: Bool) {
        skipsAds = value
        defaults.set(value, forKey: Key.skipsAds)
    }

    func setVolume(_ value: Double) {
        volume = value
        defaults.set(value, forKey: Key.volume)
    }

    func setSpeed(_ value: Double) {
        speed = Speed.clamped(value)
        defaults.set(speed, forKey: Key.speed)
    }
}

/// The speed rules: from 0.5× to 3×, in steps of 0.1, as on the phone.
public enum Speed {
    public static let range: ClosedRange<Double> = 0.5...3
    public static let step = 0.1
    /// The player's quick choices.
    public static let presets: [Double] = [1, 1.2, 1.5, 2]

    /// `value` within the range, on a step.
    public static func clamped(_ value: Double) -> Double {
        guard value.isFinite else { return 1 }
        let stepped = (value / step).rounded() * step
        return min(range.upperBound, max(range.lowerBound, (stepped * 10).rounded() / 10))
    }

    /// "1.5×", "1×".
    public static func label(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(0...1))) + "×"
    }
}
