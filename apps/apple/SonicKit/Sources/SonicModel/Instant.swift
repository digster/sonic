import Foundation

/// A moment in time at millisecond precision, the precision of every stored
/// time in Sonic (schema/README.md, "Timestamps").
///
/// Held as whole milliseconds since 1970-01-01T00:00:00Z rather than as a
/// `Date`, whose `Double` seconds since 2001 cannot promise exact milliseconds
/// across years 1 to 9999. Calendar arithmetic is done here, in the proleptic
/// Gregorian calendar that `java.time` and Python use: Foundation's Gregorian
/// `Calendar` switches to the Julian calendar before October 1582, and the
/// contract allows any year from 1.
public struct Instant: Comparable, Hashable, Sendable, CustomStringConvertible {
    public let millisecondsSinceEpoch: Int64

    public init(millisecondsSinceEpoch: Int64) {
        self.millisecondsSinceEpoch = millisecondsSinceEpoch
    }

    /// A `Date`, truncated to the millisecond.
    public init(_ date: Date) {
        let milliseconds = (date.timeIntervalSince1970 * 1000).rounded(.down)
        self.init(millisecondsSinceEpoch: Int64(milliseconds))
    }

    /// The current time at millisecond precision.
    public static func now() -> Instant {
        Instant(Date())
    }

    /// The earliest moment the contract allows: 0001-01-01T00:00:00.000Z.
    public static let first = Instant(utcYear: 1, month: 1, day: 1)
    /// The latest moment the contract allows: 9999-12-31T23:59:59.999Z.
    public static let last = Instant(
        millisecondsSinceEpoch: Instant(utcYear: 10000, month: 1, day: 1).millisecondsSinceEpoch - 1)

    public var date: Date {
        Date(timeIntervalSince1970: Double(millisecondsSinceEpoch) / 1000)
    }

    public static func < (lhs: Instant, rhs: Instant) -> Bool {
        lhs.millisecondsSinceEpoch < rhs.millisecondsSinceEpoch
    }

    public func adding(milliseconds: Int64) -> Instant {
        Instant(millisecondsSinceEpoch: millisecondsSinceEpoch + milliseconds)
    }

    public func adding(days: Int64) -> Instant {
        adding(milliseconds: days * Self.millisecondsPerDay)
    }

    public var description: String { canonical }

    // MARK: - Civil time

    static let millisecondsPerDay: Int64 = 86_400_000

    /// Midnight UTC of a date already known to be valid.
    private init(utcYear year: Int, month: Int, day: Int) {
        self.init(millisecondsSinceEpoch: CivilDate.days(year: year, month: month, day: day) * Self.millisecondsPerDay)
    }

    /// The instant of a local date and time at `offsetMinutes` east of UTC, or nil when
    /// a field is out of range (month 13, 30 February, hour 24, second 60…), the year is
    /// below 1, or the result falls outside years 1 to 9999 in UTC.
    public init?(
        year: Int, month: Int, day: Int,
        hour: Int = 0, minute: Int = 0, second: Int = 0, millisecond: Int = 0,
        offsetMinutes: Int = 0
    ) {
        guard year >= 1, (1...12).contains(month), (1...CivilDate.daysIn(month: month, year: year)).contains(day),
            (0...23).contains(hour), (0...59).contains(minute), (0...59).contains(second),
            (0...999).contains(millisecond)
        else { return nil }
        let days = CivilDate.days(year: year, month: month, day: day)
        let local =
            days * Self.millisecondsPerDay
            + Int64(((hour * 60 + minute) * 60 + second) * 1000 + millisecond)
        let instant = Instant(millisecondsSinceEpoch: local - Int64(offsetMinutes) * 60_000)
        guard instant >= .first, instant <= .last else { return nil }
        self = instant
    }

    /// The UTC calendar fields of this instant.
    public var utc: (year: Int, month: Int, day: Int, hour: Int, minute: Int, second: Int, millisecond: Int) {
        let (days, remainder) = Self.floorDivide(millisecondsSinceEpoch, Self.millisecondsPerDay)
        let (year, month, day) = CivilDate.fields(days: days)
        let ms = Int(remainder)
        return (year, month, day, ms / 3_600_000, ms / 60_000 % 60, ms / 1000 % 60, ms % 1000)
    }

    /// The canonical form of the contract: `2026-12-18T18:03:00.000Z`.
    public var canonical: String {
        let t = utc
        return "\(pad(t.year, 4))-\(pad(t.month, 2))-\(pad(t.day, 2))T"
            + "\(pad(t.hour, 2)):\(pad(t.minute, 2)):\(pad(t.second, 2)).\(pad(t.millisecond, 3))Z"
    }

    private func pad(_ value: Int, _ width: Int) -> String {
        let digits = String(value)
        return String(repeating: "0", count: max(0, width - digits.count)) + digits
    }

    /// Division rounding towards negative infinity, with a non-negative remainder.
    private static func floorDivide(_ value: Int64, _ divisor: Int64) -> (Int64, Int64) {
        let quotient = value / divisor
        let remainder = value % divisor
        return remainder < 0 ? (quotient - 1, remainder + divisor) : (quotient, remainder)
    }
}

/// Proleptic Gregorian date arithmetic (Howard Hinnant's `days_from_civil`
/// and `civil_from_days`), exact for every year Sonic can meet.
enum CivilDate {
    static func isLeap(_ year: Int) -> Bool {
        year % 4 == 0 && (year % 100 != 0 || year % 400 == 0)
    }

    static func daysIn(month: Int, year: Int) -> Int {
        switch month {
        case 2: isLeap(year) ? 29 : 28
        case 4, 6, 9, 11: 30
        default: 31
        }
    }

    /// Days since 1970-01-01 of a valid date.
    static func days(year: Int, month: Int, day: Int) -> Int64 {
        let y = Int64(month <= 2 ? year - 1 : year)
        let era = (y >= 0 ? y : y - 399) / 400
        let yearOfEra = y - era * 400
        let shiftedMonth = Int64((month + 9) % 12)  // March is 0
        let dayOfYear = (153 * shiftedMonth + 2) / 5 + Int64(day) - 1
        let dayOfEra = yearOfEra * 365 + yearOfEra / 4 - yearOfEra / 100 + dayOfYear
        return era * 146_097 + dayOfEra - 719_468
    }

    /// The date of a day counted from 1970-01-01.
    static func fields(days: Int64) -> (year: Int, month: Int, day: Int) {
        let z = days + 719_468
        let era = (z >= 0 ? z : z - 146_096) / 146_097
        let dayOfEra = z - era * 146_097
        let yearOfEra = (dayOfEra - dayOfEra / 1460 + dayOfEra / 36_524 - dayOfEra / 146_096) / 365
        let dayOfYear = dayOfEra - (365 * yearOfEra + yearOfEra / 4 - yearOfEra / 100)
        let shiftedMonth = (5 * dayOfYear + 2) / 153
        let day = Int(dayOfYear - (153 * shiftedMonth + 2) / 5 + 1)
        let month = Int(shiftedMonth < 10 ? shiftedMonth + 3 : shiftedMonth - 9)
        let year = Int(yearOfEra + era * 400) + (month <= 2 ? 1 : 0)
        return (year, month, day)
    }
}
