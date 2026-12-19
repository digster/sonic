package io.github.digster.sonic.core.data.sync

import io.github.digster.sonic.core.sync.json.JsonObject
import io.github.digster.sonic.core.sync.json.JsonString
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class SyncSupportTest {
    @get:Rule
    val temp = TemporaryFolder()

    @Test
    fun `the clock moves forward when Google's runs ahead, never back`() {
        var device = 1_000_000L
        val clock = CorrectedClock { device }

        clock.setServerOffset(1_500) // noise: the Date header has whole seconds
        assertEquals(1_000_000L, clock.nowMillis())

        clock.setServerOffset(60_000)
        assertEquals(1_060_000L, clock.nowMillis())

        clock.setServerOffset(-60_000) // this device runs ahead: left alone
        assertEquals(0L, clock.offsetMillis)
        // and never earlier than a reading already given
        assertEquals(1_060_000L, clock.nowMillis())
        device += 70_000
        assertEquals(1_070_000L, clock.nowMillis())

        clock.setServerOffset(null) // no measurement keeps the offset
        assertEquals(0L, clock.offsetMillis)
    }

    @Test
    fun `the cache gives a copy back only while Drive's checksum matches`() {
        val cache = SyncCache(temp.newFolder())
        cache.put("abc_1", "md5-1", "one".toByteArray())

        assertArrayEquals("one".toByteArray(), cache.get("abc_1", "md5-1"))
        assertNull(cache.get("abc_1", "md5-2"))
        assertNull(cache.get("abc_1", null))
        assertNull(cache.get("other", "md5-1"))
    }

    @Test
    fun `the cache forgets files no longer on Drive, and odd ids are safe`() {
        val cache = SyncCache(temp.newFolder())
        cache.put("keep", "m", "k".toByteArray())
        cache.put("drop", "m", "d".toByteArray())
        cache.put("../../etc", "m", "x".toByteArray())

        cache.retain(setOf("keep", "../../etc"))

        assertArrayEquals("k".toByteArray(), cache.get("keep", "m"))
        assertNull(cache.get("drop", "m"))
        assertArrayEquals("x".toByteArray(), cache.get("../../etc", "m"))
    }

    @Test
    fun `unknown top-level fields are kept per file`() {
        val cache = SyncCache(temp.newFolder())
        val fields = JsonObject(mapOf("future" to JsonString("yes")))

        cache.setTopLevel("saved.json", fields)
        assertEquals(fields, cache.topLevel("saved.json"))

        cache.setTopLevel("saved.json", JsonObject(emptyMap()))
        assertNull(cache.topLevel("saved.json"))

        cache.put("a", "m", "1".toByteArray())
        cache.clear()
        assertNull(cache.get("a", "m"))
    }
}
