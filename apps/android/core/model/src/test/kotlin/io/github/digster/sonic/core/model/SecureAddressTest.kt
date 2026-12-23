package io.github.digster.sonic.core.model

import org.junit.Assert.assertEquals
import org.junit.Test

/** The same cases as the Mac's `SecureAddressTests`. */
class SecureAddressTest {
    @Test
    fun `a plain address is asked for over https, unless it has a port of its own`() {
        val cases =
            listOf(
                "http://media.example.com/a.mp3?x=1" to "https://media.example.com/a.mp3?x=1",
                "HTTP://media.example.com" to "https://media.example.com",
                "http://media.example.com:80/a.mp3" to "https://media.example.com/a.mp3",
                "http://media.example.com:8000/a.mp3" to "http://media.example.com:8000/a.mp3",
                "http://media.example.com/a:8000" to "https://media.example.com/a:8000",
                "http://media.example.com?at=1:30" to "https://media.example.com?at=1:30",
                "https://media.example.com/http://b" to "https://media.example.com/http://b",
                "file:///music/a.mp3" to "file:///music/a.mp3",
                "http://media.example.com:/a" to "https://media.example.com:/a",
                "" to "",
            )
        for ((address, expected) in cases) assertEquals(expected, SecureAddress.of(address))
    }
}
