import Foundation
import Testing

@testable import SonicModel

@Suite("Instant")
struct InstantTests {
    @Test("the canonical form has three fractional digits and Z")
    func canonicalForm() throws {
        let instant = try #require(Instant(year: 2026, month: 12, day: 18, hour: 18, minute: 3, millisecond: 7))
        #expect(instant.canonical == "2026-12-18T18:03:00.007Z")
    }

    @Test("an offset is east of UTC")
    func offsets() throws {
        let local = try #require(Instant(year: 2026, month: 1, day: 1, hour: 1, offsetMinutes: 60))
        #expect(local.canonical == "2026-01-01T00:00:00.000Z")
        let west = try #require(Instant(year: 2025, month: 12, day: 31, hour: 19, offsetMinutes: -300))
        #expect(west.canonical == "2026-01-01T00:00:00.000Z")
    }

    @Test("years 1 to 9999 are the range, in UTC")
    func range() {
        #expect(Instant.first.canonical == "0001-01-01T00:00:00.000Z")
        #expect(Instant.last.canonical == "9999-12-31T23:59:59.999Z")
        // Year 1 at +01:00 falls in year 0 in UTC.
        #expect(Instant(year: 1, month: 1, day: 1, offsetMinutes: 60) == nil)
        #expect(Instant(year: 9999, month: 12, day: 31, hour: 23, offsetMinutes: -60) == nil)
        #expect(Instant(year: 0, month: 6, day: 1) == nil)
    }

    @Test("impossible fields are refused")
    func impossibleFields() {
        #expect(Instant(year: 2026, month: 2, day: 29) == nil)
        #expect(Instant(year: 2024, month: 2, day: 29) != nil)
        #expect(Instant(year: 1900, month: 2, day: 29) == nil)
        #expect(Instant(year: 2000, month: 2, day: 29) != nil)
        #expect(Instant(year: 2026, month: 13, day: 1) == nil)
        #expect(Instant(year: 2026, month: 4, day: 31) == nil)
        #expect(Instant(year: 2026, month: 1, day: 1, hour: 24) == nil)
        #expect(Instant(year: 2026, month: 1, day: 1, second: 60) == nil)
    }

    @Test("dates before 1582 are proleptic Gregorian, unlike Foundation's calendar")
    func prolepticGregorian() throws {
        // 1582-10-10 does not exist in Foundation's Gregorian calendar (the Julian
        // switch skips 5 to 14 October); java.time and Python count it like any day.
        let day = try #require(Instant(year: 1582, month: 10, day: 10))
        #expect(day.canonical == "1582-10-10T00:00:00.000Z")
        // Day numbers from java.time's LocalDate.toEpochDay.
        #expect(day.millisecondsSinceEpoch / 86_400_000 == -141_432)
        #expect(Instant.first.millisecondsSinceEpoch == -62_135_596_800_000)
    }

    @Test("calendar fields round-trip across the whole range")
    func roundTrip() {
        var generator = SystemRandomNumberGenerator()
        for _ in 0..<5000 {
            let ms = Int64.random(
                in: Instant.first.millisecondsSinceEpoch...Instant.last.millisecondsSinceEpoch, using: &generator)
            let instant = Instant(millisecondsSinceEpoch: ms)
            let t = instant.utc
            let again = Instant(
                year: t.year, month: t.month, day: t.day, hour: t.hour, minute: t.minute, second: t.second,
                millisecond: t.millisecond)
            #expect(again == instant)
        }
    }

    @Test("a Date is truncated to the millisecond")
    func fromDate() {
        let date = Date(timeIntervalSince1970: 1_766_080_980.123_9)
        #expect(Instant(date).millisecondsSinceEpoch == 1_766_080_980_123)
        #expect(Instant(Date(timeIntervalSince1970: -0.000_5)).millisecondsSinceEpoch == -1)
    }
}
