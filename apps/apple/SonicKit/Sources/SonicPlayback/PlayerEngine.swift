import Foundation
import SonicLibrary
import SonicModel

/// What the engine reports. Times are seconds.
public enum EngineEvent: Sendable, Equatable {
    /// Whether the person wants sound (`playing`), and whether the engine is
    /// waiting for data to give it (`buffering`). Sound is coming out only when
    /// `playing && !buffering`.
    case status(playing: Bool, buffering: Bool)
    /// The item's real length, once the engine knows it.
    case duration(Double)
    /// Where playback is: about twice a second while playing, and after a seek.
    case time(Double)
    /// The item played to its end.
    case ended
    /// It did so while nobody here could tell (the Mac slept, a speaker plays on by
    /// itself): it is over, and nothing should start to play because of it now.
    case endedUnheard
    /// The item cannot play; the message is the system's, for the log.
    case failed(String, isFileMissing: Bool)
    /// Chapters found inside the audio file (QuickTime chapters in M4A, ID3
    /// chapters in MP3 where AVFoundation reads them), sorted and tidied.
    case chapters([Chapter])
}

/// What is done to the sound of every episode, on this Mac.
public struct SoundSettings: Sendable, Equatable {
    /// Pauses are shortened, in downloaded episodes.
    public var trimsSilence: Bool
    /// Speech comes up to one level.
    public var boostsVoice: Bool

    public init(trimsSilence: Bool = false, boostsVoice: Bool = false) {
        self.trimsSilence = trimsSilence
        self.boostsVoice = boostsVoice
    }
}

/// The audio engine under the player: one item at a time, loaded, played,
/// paused and moved. `AVPlayerEngine` plays on this Mac and `SpeakerEngine` on a
/// speaker; tests drive a fake, so the player's rules are checked without sound.
@MainActor
public protocol PlayerEngine: AnyObject {
    /// Receives every event, on the main actor.
    var onEvent: (@MainActor (EngineEvent) -> Void)? { get set }

    /// Whether it can play a file on this Mac; else it is given the stream.
    var playsFiles: Bool { get }
    /// The speeds it can play at.
    var rates: ClosedRange<Double> { get }

    /// Replaces the item with the audio of `episode`, paused at `startAt`.
    func load(_ episode: PlayableEpisode, startAt: Double)
    /// Plays at `rate` (1 is normal speed).
    func play(rate: Double)
    func pause()
    /// Moves to `seconds`, precisely.
    func seek(to seconds: Double)
    /// Changes the speed; takes effect at once when playing.
    func setRate(_ rate: Double)
    /// Changes what is done to the sound; takes effect at once, or within seconds.
    /// Times stay places in the episode, whatever is left out of it.
    func setSound(_ sound: SoundSettings)
    /// From 0 to 1, as an amplitude: the volume chosen, less the sleep timer's fade.
    func setVolume(_ volume: Float)
    /// Drops the item.
    func unload()
    /// Where playback is now, in seconds.
    var currentTime: Double { get }
}

extension PlayerEngine {
    public var playsFiles: Bool { true }
    public var rates: ClosedRange<Double> { Speed.range }
}
