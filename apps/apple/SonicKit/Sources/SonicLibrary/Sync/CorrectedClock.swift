import SonicModel
import Synchronization

/// The clock every synced change is stamped with (plan, "Sync edge cases":
/// device clocks disagree). It is this Mac's clock, moved forward when Drive
/// shows it running behind Google's, so changes made here are not taken as older
/// than they are and lose to stale ones from another device.
///
/// It only ever moves forward. A clock found running ahead is left as it is:
/// moving it back could stamp a new change earlier than this Mac's previous one,
/// and the merge would then keep the previous one. Offsets under
/// `thresholdMilliseconds` are noise (the Date header has whole seconds) and are
/// ignored too. Every reading is at least the one before, within the process.
/// The phone's `CorrectedClock`.
public final class CorrectedClock: ChangeClock {
    public static let thresholdMilliseconds: Int64 = 2_000

    private let base: any ChangeClock
    private let state = Mutex<(offset: Int64, last: Instant?)>((0, nil))

    public init(base: any ChangeClock = SystemClock()) {
        self.base = base
    }

    /// How far this clock is moved forward, in milliseconds.
    public var offset: Int64 { state.withLock { $0.offset } }

    /// Takes Drive's latest measurement of Google's clock minus this one; nil keeps the current offset.
    public func setServerOffset(_ milliseconds: Int64?) {
        guard let milliseconds else { return }
        state.withLock { $0.offset = milliseconds >= Self.thresholdMilliseconds ? milliseconds : 0 }
    }

    public func now() -> Instant {
        let reading = base.now()
        return state.withLock { state in
            let now = max(reading.adding(milliseconds: state.offset), state.last ?? .first)
            state.last = now
            return now
        }
    }
}
