import Foundation
import SonicModel

/// Small text helpers for episode lists, matching the phone's `Formatting`.
public enum Formatting {
    /// "4 Dec" (in the locale's own order), with the year added outside the current year.
    public static func date(
        _ milliseconds: Int64?, now: Date = Date(), calendar: Calendar = .current, locale: Locale = .current
    ) -> String? {
        guard let milliseconds else { return nil }
        let date = Instant(millisecondsSinceEpoch: milliseconds).date
        var style = Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone)
            .day().month(.abbreviated)
        if calendar.component(.year, from: date) != calendar.component(.year, from: now) {
            style = style.year()
        }
        return date.formatted(style)
    }

    /// "44 min", "1 h 5 min", "1 h", "45 s"; nil for an unknown or empty length.
    public static func duration(_ seconds: Int64?) -> String? {
        guard let seconds, seconds > 0 else { return nil }
        let hours = seconds / 3600
        let minutes = seconds % 3600 / 60
        return switch (hours, minutes) {
        case (1..., 1...): "\(hours) h \(minutes) min"
        case (1..., _): "\(hours) h"
        case (_, 1...): "\(minutes) min"
        default: "\(seconds) s"
        }
    }

    /// "12 min left" for an episode in progress; nil when its length is unknown.
    public static func remaining(positionSec: Int64, durationSec: Int64?) -> String? {
        guard let durationSec, let left = duration(max(0, durationSec - positionSec)) else { return nil }
        return "\(left) left"
    }

    /// A player's clock: "4:05", "1:02:03"; "0:00" for nothing known.
    public static func clock(_ seconds: Double) -> String {
        let total = seconds.isFinite ? max(0, Int64(seconds.rounded(.down))) : 0
        let hours = total / 3600
        let minutes = total % 3600 / 60
        let secs = total % 60
        let twoDigits = { (value: Int64) in value < 10 ? "0\(value)" : "\(value)" }
        return hours > 0 ? "\(hours):\(twoDigits(minutes)):\(twoDigits(secs))" : "\(minutes):\(twoDigits(secs))"
    }
}
