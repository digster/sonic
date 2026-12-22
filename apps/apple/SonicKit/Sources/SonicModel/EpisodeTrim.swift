/// What a show's skips leave of its episodes. The rules and their cases are
/// shared with the phone (fixtures/show-skips). Times are whole seconds.
public struct EpisodeTrim: Sendable, Equatable {
    public let introSec: Int64
    public let outroSec: Int64

    public init(introSec: Int64? = nil, outroSec: Int64? = nil) {
        self.introSec = max(0, introSec ?? 0)
        self.outroSec = max(0, outroSec ?? 0)
    }

    /// Where the intro ends in an episode of this length (nil when it is not known); 0 without one.
    public func introEnd(durationSec: Int64?) -> Int64 {
        applies(to: durationSec) ? introSec : 0
    }

    /// Where the outro begins; nil without one, or when the length is not known.
    public func outroStart(durationSec: Int64?) -> Int64? {
        guard let durationSec, durationSec > 0, outroSec > 0, applies(to: durationSec) else { return nil }
        return durationSec - outroSec
    }

    /// Where an episode left at `leftAtSec` goes on by itself: never within the intro.
    public func start(leftAtSec: Int64, durationSec: Int64?) -> Int64 {
        max(leftAtSec, introEnd(durationSec: durationSec))
    }

    /// Skips that would leave nothing of an episode are for longer ones.
    private func applies(to durationSec: Int64?) -> Bool {
        guard let durationSec, durationSec > 0 else { return true }
        // Compared without adding, so no number from a file can overflow.
        return introSec < durationSec && outroSec < durationSec - introSec
    }
}
