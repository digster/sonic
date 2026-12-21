import SonicModel

/// When the sleep timer stops playback: after some minutes, or at the end of
/// the episode or of the chapter playing. The choices are the phone's.
public enum SleepSetting: Sendable, Equatable, Hashable {
    case minutes(Int)
    case endOfEpisode
    case endOfChapter

    /// The minute choices.
    public static let minuteChoices = [5, 15, 30, 45, 60]
}

/// The sleep timer that is set: what it waits for and, for minutes, when it
/// runs out (wall clock, so it counts down whether or not anything plays).
public struct SleepTimer: Sendable, Equatable {
    /// The last seconds are faded out rather than cut.
    public static let fadeSeconds: Double = 10

    public let setting: SleepSetting
    /// When a minutes timer runs out; nil for the end of an episode or chapter.
    public let deadline: Instant?

    public init(_ setting: SleepSetting, now: Instant) {
        self.setting = setting
        if case .minutes(let minutes) = setting {
            deadline = now.adding(milliseconds: Int64(minutes) * 60_000)
        } else {
            deadline = nil
        }
    }

    /// Seconds until a minutes timer runs out (never below 0); nil for the others.
    public func remaining(now: Instant) -> Double? {
        deadline.map { max(0, Double($0.millisecondsSinceEpoch - now.millisecondsSinceEpoch) / 1000) }
    }

    /// The volume for `secondsLeft` before the stop: full until the fade, then
    /// down to nothing in a straight line.
    public static func volume(secondsLeft: Double) -> Float {
        Float(min(1, max(0, secondsLeft / fadeSeconds)))
    }
}
