/// Where an episode stands, shown wherever it is listed (plan, "Progress is
/// always visible"): a dot for unplayed, a bar for in progress, a tick for played.
public enum EpisodeState: Sendable, Equatable {
    case unplayed
    case inProgress(positionSec: Int64, durationSec: Int64?)
    case played

    /// The state for a progress record's fields; nil fields mean no record.
    public init(positionSec: Int64?, durationSec: Int64?, played: Bool?) {
        if played == true {
            self = .played
        } else if let positionSec, positionSec > 0 {
            self = .inProgress(positionSec: positionSec, durationSec: durationSec)
        } else {
            self = .unplayed
        }
    }

    /// How far through an episode in progress is, from 0 to 1; 0 when its length is unknown.
    public var fraction: Double {
        guard case .inProgress(let position, let duration) = self, let duration, duration > 0 else { return 0 }
        return min(1, max(0, Double(position) / Double(duration)))
    }
}

extension Episode {
    /// The episode's state from its progress; unplayed when it has none.
    public var state: EpisodeState {
        EpisodeState(
            positionSec: progress?.positionSec, durationSec: progress?.durationSec ?? durationSec,
            played: progress?.played)
    }
}
