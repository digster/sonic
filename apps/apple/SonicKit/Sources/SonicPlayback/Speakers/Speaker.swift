import Foundation
import SonicLibrary
import SonicModel

/// An episode, as a speaker is given it: it fetches the audio from the publisher itself.
public struct SpeakerMedia: Sendable, Equatable {
    /// The episode's name between Sonic's devices (`id(of:)`).
    public let id: String
    public let url: URL
    public let type: String
    public let title: String?
    public let show: String?
    public let artworkURL: String?

    /// What an episode is when its feed does not say.
    public static let defaultType = "audio/mpeg"

    public init(_ episode: PlayableEpisode) {
        id = Self.id(of: episode.ref)
        url = episode.audioURL
        type = episode.audioType ?? Self.defaultType
        title = episode.title
        show = episode.showTitle
        artworkURL = episode.artworkURL
    }

    /// The phone's media id (`MediaIds`), so either knows what the other is playing: the
    /// show's id, which always has 36 characters, a slash, and the episode's key.
    public static func id(of ref: EpisodeRef) -> String { "\(ref.showID)/\(ref.guid)" }

    /// The episode with this id; nil for what is not Sonic's.
    public static func ref(of id: String) -> EpisodeRef? {
        let characters = Array(id.unicodeScalars)
        guard characters.count > 37, characters[36] == "/", UUID(uuidString: string(characters[..<36])) != nil
        else { return nil }
        return EpisodeRef(showID: string(characters[..<36]), guid: string(characters[37...]))
    }

    private static func string(_ scalars: ArraySlice<Unicode.Scalar>) -> String {
        String(String.UnicodeScalarView(scalars))
    }
}

/// What a speaker says it is doing.
public struct SpeakerStatus: Sendable, Equatable {
    public enum Phase: Sendable, Equatable {
        /// Nothing of ours is loaded: not yet, or it was stopped from elsewhere ("Hey Google, stop").
        case idle
        case buffering
        case playing
        case paused
        /// The episode played to its end.
        case ended
        /// The same, while the Mac slept or the speaker was out of reach: old news, after
        /// which nothing starts to play by itself.
        case endedUnheard
        /// The speaker cannot play the episode, or cannot reach it.
        case failed
        /// Something else plays there now: another app, or an episode from another device.
        case taken
        /// The speaker is out of reach, and has been for too long.
        case lost
    }

    public var phase: Phase
    /// Seconds. An episode that stopped or failed is where it was last known to be.
    public var position: Double
    public var duration: Double?

    public init(_ phase: Phase, position: Double = 0, duration: Double? = nil) {
        self.phase = phase
        self.position = position
        self.duration = duration
    }
}

/// A speaker that playback goes to, over the network. Google Cast's is SonicCast's
/// `CastSpeaker`; the tests have one of their own.
@MainActor
public protocol Speaker: AnyObject {
    /// Called when `status`, `volume` or `isMuted` may have changed.
    var onChange: (@MainActor () -> Void)? { get set }

    /// As things stand now, the position included.
    var status: SpeakerStatus { get }

    /// What was playing on it when it was connected to, if that is Sonic's: an episode
    /// that another device put there, or this Mac before it was quit.
    var playing: SpeakerMediaPlaying? { get }

    /// Makes the episode in `playing` ours, as it is: the device that looked after it lets go.
    func takeOver() async

    /// Returns once the speaker has the episode, or could not take it; `status` tells.
    func load(_ media: SpeakerMedia, startAt: Double, play: Bool, rate: Double) async
    func play()
    func pause()
    func seek(to seconds: Double)
    func setRate(_ rate: Double)

    /// From 0 to 1.
    var volume: Double { get }
    var isMuted: Bool { get }
    func setVolume(_ volume: Double)
    func setMuted(_ muted: Bool)

    /// The Mac is about to sleep: nothing is known from here on.
    func rest()
    /// The Mac is awake again: finds out how things stand.
    func wake()

    /// Ends the connection. With `stopping`, what we play there ends too; else it plays on.
    func close(stopping: Bool)
}

/// An episode of Sonic's that is on a speaker already.
public struct SpeakerMediaPlaying: Sendable, Equatable {
    public let ref: EpisodeRef
    public let status: SpeakerStatus
    public let rate: Double
    /// Put there by this Mac, and by nobody else since.
    public let isOurs: Bool

    public init(ref: EpisodeRef, status: SpeakerStatus, rate: Double, isOurs: Bool) {
        self.ref = ref
        self.status = status
        self.rate = rate
        self.isOurs = isOurs
    }
}

/// A speaker, a group of them, or a TV, that can be chosen.
public struct SpeakerDevice: Sendable, Equatable, Identifiable, Codable {
    public enum Kind: String, Sendable, Codable {
        case speaker
        case group
        case tv
    }

    public let id: String
    public let name: String
    public let kind: Kind

    public init(id: String, name: String, kind: Kind) {
        self.id = id
        self.name = name
        self.kind = kind
    }
}

/// What a speaker in the list is busy with.
public enum SpeakerActivity: Sendable, Equatable {
    /// An episode of Sonic's, from another device.
    case episode(title: String?, isPlaying: Bool)
    /// Another app: its name.
    case app(String)
}

/// Whether the speakers can be looked for.
public enum SpeakerSearch: Sendable, Equatable {
    case off
    case looking
    /// macOS does not let Sonic see the local network.
    case notAllowed
}

/// The speakers in reach. Google Cast's are SonicCast's `CastSpeakers`.
@MainActor
public protocol Speakers: AnyObject {
    /// Called with what is in reach, by name, whenever that changes, while they are looked for.
    var onFound: (@MainActor ([SpeakerDevice]) -> Void)? { get set }
    var onSearch: (@MainActor (SpeakerSearch) -> Void)? { get set }
    func startLooking()
    func stopLooking()
    /// What a speaker is busy with; nil when it is not, or does not say.
    func activity(of id: String) async -> SpeakerActivity?
    /// Connects to a speaker, looking for it first if need be. What plays there plays on.
    func connect(to id: String) async throws -> any Speaker
}

/// No speakers at all, for previews and the test host, which must not ask for the network.
@MainActor
public final class NoSpeakers: Speakers {
    private struct None: Error {}

    public var onFound: (@MainActor ([SpeakerDevice]) -> Void)?
    public var onSearch: (@MainActor (SpeakerSearch) -> Void)?

    public init() {}
    public func startLooking() {}
    public func stopLooking() {}
    public func activity(of id: String) async -> SpeakerActivity? { nil }
    public func connect(to id: String) async throws -> any Speaker { throw None() }
}
