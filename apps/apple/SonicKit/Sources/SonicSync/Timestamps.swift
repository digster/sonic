import SonicModel

/// A text that is not a timestamp the contract accepts.
public struct TimestampError: Error, CustomStringConvertible, Sendable {
    public let description: String
}

/// Timestamps in the Drive files (schema/README.md, "Timestamps").
///
/// Reading is tolerant: any RFC 3339 date-time, `Z` or an offset, any number
/// of fractional digits (truncated to milliseconds). Writing is strict: UTC,
/// three fractional digits, `Z` (`Instant.canonical`). A value must be a real
/// moment within years 1 to 9999.
public enum Timestamps {
    // Whole-string match on scalars; [0-9] keeps the digits ASCII.
    private nonisolated(unsafe) static let rfc3339 =
        #/([0-9]{4})-([0-9]{2})-([0-9]{2})T([0-9]{2}):([0-9]{2}):([0-9]{2})(?:\.([0-9]+))?(?:Z|([+\-])([0-9]{2}):([0-9]{2}))/#
        .matchingSemantics(.unicodeScalar)

    public static func parse(_ text: String) throws(TimestampError) -> Instant {
        guard let match = text.wholeMatch(of: rfc3339) else {
            throw TimestampError(description: "not an RFC 3339 timestamp: \(text)")
        }
        let groups = match.output
        let fraction = groups.7.map { String($0.prefix(3)) } ?? ""
        let millisecond = Int(fraction + String(repeating: "0", count: 3 - fraction.count))!
        var offset = 0
        if let sign = groups.8, let hours = groups.9.flatMap({ Int($0) }), let minutes = groups.10.flatMap({ Int($0) })
        {
            guard hours <= 23, minutes <= 59 else { throw TimestampError(description: "offset out of range: \(text)") }
            offset = (sign == "-" ? -1 : 1) * (hours * 60 + minutes)
        }
        guard
            let instant = Instant(
                year: Int(groups.1)!, month: Int(groups.2)!, day: Int(groups.3)!,
                hour: Int(groups.4)!, minute: Int(groups.5)!, second: Int(groups.6)!,
                millisecond: millisecond, offsetMinutes: offset)
        else {
            throw TimestampError(description: "not a real moment within years 1 to 9999 in UTC: \(text)")
        }
        return instant
    }

    /// The canonical form: `2026-12-18T18:03:00.000Z`.
    public static func format(_ instant: Instant) -> String {
        instant.canonical
    }

    public static func canonical(_ text: String) throws(TimestampError) -> String {
        try parse(text).canonical
    }
}
