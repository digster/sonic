package io.github.digster.sonic.core.sync

import org.junit.Assert.assertEquals
import org.junit.Assert.assertThrows
import org.junit.Test

/** The same vectors as tools/tests/test_timeutil.py, plus the range rules. */
class TimestampsTest {
    @Test
    fun `timestamps are rewritten in canonical form`() {
        mapOf(
            "2026-12-18T18:03:00Z" to "2026-12-18T18:03:00.000Z",
            "2026-12-18T18:03:00.5Z" to "2026-12-18T18:03:00.500Z",
            "2026-12-18T18:03:00.123999Z" to "2026-12-18T18:03:00.123Z",
            "2026-12-18T19:03:00+01:00" to "2026-12-18T18:03:00.000Z",
            "2026-12-31T23:30:00-01:00" to "2027-01-01T00:30:00.000Z",
            "2026-01-01T12:00:00+23:59" to "2025-12-31T12:01:00.000Z",
            "0001-01-01T00:30:00-01:00" to "0001-01-01T01:30:00.000Z",
        ).forEach { (raw, canonical) -> assertEquals(raw, canonical, Timestamps.canonical(raw)) }
    }

    @Test
    fun `bad timestamps are refused`() {
        listOf(
            "2026-02-30T00:00:00Z",
            "2026-12-18 18:03:00Z",
            "2026-12-18T18:03:00",
            "2026-12-18T24:00:00Z",
            "2026-12-18T23:59:60Z",
            "2026-12-18T18:03:00Z\n",
            "2026-12-18T12:00:00+24:00",
            "0000-06-01T00:00:00Z",
            "0001-01-01T00:30:00+01:00",
            "9999-12-31T23:30:00-01:00",
            "２０２６-12-18T18:03:00Z",
            "yesterday",
            "",
        ).forEach { raw -> assertThrows(raw, IllegalArgumentException::class.java) { Timestamps.parse(raw) } }
    }
}
