package io.github.digster.sonic.core.model

/**
 * The address to ask the network for what a publisher put at a plain `http://` one
 * (`SecureAddress` on the Mac). Android and macOS refuse such a request, and hosts
 * that once were plain nearly always answer over https by now: in December 2026
 * three of 37 surveyed shows still gave some audio this way, and all of it can be had
 * over https. What is stored and synced stays as the feed has it.
 */
object SecureAddress {
    /**
     * [address] over https. One with a port of its own stays as it is: what listens
     * there speaks plain http, and would not understand.
     */
    fun of(address: String): String {
        if (!address.startsWith(PLAIN, ignoreCase = true)) return address
        val rest = address.substring(PLAIN.length)
        val end = rest.indexOfAny(charArrayOf('/', '?', '#')).let { if (it < 0) rest.length else it }
        val host = rest.substring(0, end).removeSuffix(":80")
        return if (PORT.containsMatchIn(host)) address else "https://$host${rest.substring(end)}"
    }

    private const val PLAIN = "http://"
    private val PORT = Regex(""":\d+$""")
}
