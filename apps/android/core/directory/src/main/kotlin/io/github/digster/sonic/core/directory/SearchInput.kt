package io.github.digster.sonic.core.directory

import io.github.digster.sonic.core.model.FeedAddress
import io.github.digster.sonic.core.model.asciiLowercase
import io.github.digster.sonic.core.model.collapseWhiteSpace
import io.github.digster.sonic.core.model.hasWhiteSpace
import io.github.digster.sonic.core.model.startsWithAsciiIgnoringCase
import io.github.digster.sonic.core.model.trimWhiteSpace

/**
 * What was typed or pasted into the search field: words, a feed address, or a
 * link to a show on Apple Podcasts or Spotify. The rules are
 * fixtures/directory/README.md ("Pasted text"); a port of `discovery.classify`
 * in tools/ and `SearchInput` on the Mac.
 */
sealed interface SearchInput {
    /** The services whose links Sonic recognises. */
    enum class Service(
        val key: String,
    ) {
        APPLE("apple"),
        SPOTIFY("spotify"),
    }

    /** Nothing but white space. */
    data object Empty : SearchInput

    /** Words to search the directory for, white space collapsed. */
    data class Terms(
        val text: String,
    ) : SearchInput

    /** A web address to follow as a feed, normalised as following does. */
    data class Feed(
        val url: String,
    ) : SearchInput

    /** An Apple Podcasts show, by its directory id. */
    data class Apple(
        val id: Long,
    ) : SearchInput

    /** A Spotify show, by its id; its page names the show. */
    data class SpotifyShow(
        val id: String,
    ) : SearchInput

    /** A Spotify episode, by its id; its page names its show. */
    data class SpotifyEpisode(
        val id: String,
    ) : SearchInput

    /** A link Sonic cannot use: another page on a known service, or (null) an address not on the web. */
    data class Unsupported(
        val service: Service?,
    ) : SearchInput

    companion object {
        private val APPLE_HOSTS = setOf("podcasts.apple.com", "itunes.apple.com")
        private val SPOTIFY_HOSTS = setOf("open.spotify.com", "play.spotify.com", "spotify.link", "spotify.app.link")

        /** Reads what the search field was given. */
        fun classify(text: String): SearchInput {
            val trimmed = text.trimWhiteSpace()
            return when {
                trimmed.isEmpty() -> Empty
                trimmed.startsWithAsciiIgnoringCase("spotify:") -> spotifyUri(trimmed)
                isAddress(trimmed) -> address(trimmed)
                else -> Terms(trimmed.collapseWhiteSpace())
            }
        }

        /** Whether trimmed text is meant as a web address rather than words. */
        private fun isAddress(text: String): Boolean =
            "://" in text ||
                text.startsWithAsciiIgnoringCase("feed:") ||
                (!text.hasWhiteSpace() && '.' in text && '/' in text)

        /** `spotify:show:<id>` or `spotify:episode:<id>`. */
        private fun spotifyUri(text: String): SearchInput {
            val parts = text.split(':')
            return if (parts.size == 3) spotify(parts[1], parts[2]) else Unsupported(Service.SPOTIFY)
        }

        /** A web address: a show on Apple Podcasts or Spotify, or a feed to follow. */
        private fun address(text: String): SearchInput {
            val url = FeedAddress.normalise(text) ?: return Unsupported(null)
            val (host, segments) = hostAndPath(url)
            return when (host) {
                in APPLE_HOSTS -> apple(segments)
                in SPOTIFY_HOSTS -> spotifyPath(segments)
                else -> Feed(url)
            }
        }

        /**
         * The host with ASCII capitals made small (no user, port or `www.`) and the
         * path's non-empty segments. Every delimiter is ASCII and no half of a
         * surrogate pair is, so splitting UTF-16 here is exact.
         */
        internal fun hostAndPath(url: String): Pair<String, List<String>> {
            val rest = url.substringAfter("://")
            val authorityEnd = rest.indexOfAny(charArrayOf('/', '?', '#')).let { if (it < 0) rest.length else it }
            val authority = rest.substring(0, authorityEnd).substringAfterLast('@')
            val host = authority.substringBefore(':').asciiLowercase().removePrefix("www.")
            val after = rest.substring(authorityEnd)
            val pathEnd = after.indexOfAny(charArrayOf('?', '#')).let { if (it < 0) after.length else it }
            return host to after.substring(0, pathEnd).split('/').filter { it.isNotEmpty() }
        }

        /** An Apple Podcasts address: the first `id<digits>` segment after a `podcast` segment. */
        private fun apple(segments: List<String>): SearchInput {
            val podcast = segments.indexOf("podcast")
            if (podcast < 0) return Unsupported(Service.APPLE)
            for (segment in segments.drop(podcast + 1)) {
                val digits = segment.removePrefix("id")
                if (!segment.startsWith("id") || digits.isEmpty() || !digits.all { it in '0'..'9' }) continue
                // Too many digits for a Long is past 2^53 − 1 too.
                val id = digits.toLongOrNull()?.takeIf { it in 1..DirectoryAnswer.MAX_ID } ?: break
                return Apple(id)
            }
            return Unsupported(Service.APPLE)
        }

        /** A Spotify address: `[embed/][intl-xx/](show|episode)/<id>`. */
        private fun spotifyPath(segments: List<String>): SearchInput {
            val rest = segments.dropWhile { it == "embed" || it.startsWith("intl-") }
            return if (rest.size >= 2) spotify(rest[0], rest[1]) else Unsupported(Service.SPOTIFY)
        }

        private fun spotify(
            kind: String,
            id: String,
        ): SearchInput {
            val isId = id.length == 22 && id.all { it in '0'..'9' || it in 'A'..'Z' || it in 'a'..'z' }
            return when {
                !isId -> Unsupported(Service.SPOTIFY)
                kind == "show" -> SpotifyShow(id)
                kind == "episode" -> SpotifyEpisode(id)
                else -> Unsupported(Service.SPOTIFY)
            }
        }
    }
}
