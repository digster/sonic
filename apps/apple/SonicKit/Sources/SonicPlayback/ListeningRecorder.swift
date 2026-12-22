import SonicModel

/// A write the recorder asks for. The player hands them to the library in the
/// order they were made.
public enum ListeningEffect: Sendable, Equatable {
    /// Where the episode is now.
    case saveProgress(EpisodeRef, positionSec: Int64, durationSec: Int64?, played: Bool)
    /// One stretch of listening, for the history.
    case recordListening(EpisodeRef, startedAt: Instant, listenedSec: Int64, completed: Bool)
}

/// Turns what the player does into listening state: a port of the phone's
/// `PlaybackRecorder` (`:core:playback`), with the same rules.
///
/// - The position is saved on every tick while playing, on pause, on a seek
///   and before an episode still playing is replaced, so the other device can
///   resume within seconds.
/// - An episode that plays to its end is marked played, its position reset.
/// - Each stretch from play to pause (or end, or replacement) becomes one
///   history entry of the real time listened, if it lasted `minimumStretchSec`.
///
/// A value type with no player or database in it: each call returns the
/// writes it wants, so the rules are tested on their own.
public struct ListeningRecorder: Sendable {
    public let minimumStretchSec: Int64

    /// The episode being recorded.
    public private(set) var episode: EpisodeRef?
    private var stretchStartedAt: Instant?
    private var endedCurrent = false

    public init(minimumStretchSec: Int64 = 10) {
        self.minimumStretchSec = minimumStretchSec
    }

    /// A new episode became current.
    public mutating func started(_ ref: EpisodeRef) {
        episode = ref
        stretchStartedAt = nil
        endedCurrent = false
    }

    /// The player started or stopped making sound (not at the end of the episode).
    public mutating func playingChanged(
        _ isPlaying: Bool, position: Double, duration: Double?, now: Instant
    ) -> [ListeningEffect] {
        guard let ref = episode else { return [] }
        if isPlaying {
            if stretchStartedAt == nil { stretchStartedAt = now }
            endedCurrent = false  // played again after its end
            return []
        }
        // The engine may report the stop that follows the end; the episode
        // stays played (a save here would make it unplayed at its last second).
        guard !endedCurrent else { return [] }
        return closeStretch(ref, completed: false, now: now) + [save(ref, position, duration)]
    }

    /// Called periodically while playing.
    public mutating func tick(position: Double, duration: Double?) -> [ListeningEffect] {
        guard let ref = episode, stretchStartedAt != nil else { return [] }
        return [save(ref, position, duration)]
    }

    /// The listener jumped: a skip, the scrubber, a chapter. Saved at once,
    /// because while paused no tick or pause follows, and a jump made just
    /// before quitting would otherwise be lost (found on the phone's first run).
    /// An episode that ended stays played until it plays again.
    public mutating func seeked(position: Double, duration: Double?) -> [ListeningEffect] {
        guard let ref = episode, !endedCurrent else { return [] }
        return [save(ref, position, duration)]
    }

    /// The current episode played to its end. Safe to call twice.
    public mutating func ended(duration: Double?, now: Instant) -> [ListeningEffect] {
        guard let ref = episode, !endedCurrent else { return [] }
        endedCurrent = true
        return closeStretch(ref, completed: true, now: now) + [
            .saveProgress(ref, positionSec: 0, durationSec: duration.map(Self.wholeSeconds), played: true)
        ]
    }

    /// The current episode is about to be replaced, or playback is ending.
    ///
    /// Only an open stretch has a place left to save: pausing and seeking saved
    /// theirs at once. An episode that only sat here paused must save nothing.
    /// Its place may be older than one sync has brought to the library since,
    /// and saving it would also turn a finished episode back into an unplayed one.
    public mutating func leaving(position: Double, duration: Double?, now: Instant) -> [ListeningEffect] {
        guard let ref = episode else { return [] }
        let wasPlaying = stretchStartedAt != nil
        var effects = closeStretch(ref, completed: false, now: now)
        if wasPlaying && !endedCurrent { effects.append(save(ref, position, duration)) }
        episode = nil
        return effects
    }

    private mutating func closeStretch(_ ref: EpisodeRef, completed: Bool, now: Instant) -> [ListeningEffect] {
        guard let started = stretchStartedAt else { return [] }
        stretchStartedAt = nil
        let listened = (now.millisecondsSinceEpoch - started.millisecondsSinceEpoch) / 1000
        guard listened >= minimumStretchSec else { return [] }
        return [.recordListening(ref, startedAt: started, listenedSec: listened, completed: completed)]
    }

    private func save(_ ref: EpisodeRef, _ position: Double, _ duration: Double?) -> ListeningEffect {
        .saveProgress(
            ref, positionSec: Self.wholeSeconds(max(0, position)), durationSec: duration.map(Self.wholeSeconds),
            played: false)
    }

    /// Positions and lengths are whole seconds in the contract, rounded down.
    static func wholeSeconds(_ seconds: Double) -> Int64 {
        seconds.isFinite ? Int64(seconds.rounded(.down)) : 0
    }
}
