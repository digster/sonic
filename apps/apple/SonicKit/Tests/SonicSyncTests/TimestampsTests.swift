import Testing

@testable import SonicSync

@Suite("Timestamps")
struct TimestampsTests {
    @Test("any RFC 3339 form reads; the canonical form is written")
    func tolerantReading() throws {
        #expect(try Timestamps.canonical("2026-12-18T18:03:00Z") == "2026-12-18T18:03:00.000Z")
        #expect(try Timestamps.canonical("2026-12-18T19:03:00.123456+01:00") == "2026-12-18T18:03:00.123Z")
        #expect(try Timestamps.canonical("2026-12-18T18:03:00.9999Z") == "2026-12-18T18:03:00.999Z")  // truncated
        #expect(try Timestamps.canonical("2026-12-31T23:30:00-01:00") == "2027-01-01T00:30:00.000Z")
    }

    @Test("what is not a real moment is refused")
    func refusals() {
        for text in [
            "2026-02-30T00:00:00Z", "2026-12-18T24:00:00Z", "2026-12-18T18:03:00", "2026-12-18 18:03:00Z",
            "2026-12-18T18:03:00Z\n", "0000-06-01T00:00:00Z", "0001-01-01T00:30:00+01:00",
            "2026-12-18T18:03:00+24:00", "２０２６-12-18T18:03:00Z", "2026-12-18t18:03:00Z",
        ] {
            #expect((try? Timestamps.parse(text)) == nil, "\(text)")
        }
    }
}
