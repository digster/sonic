package io.github.digster.sonic.core.model

import java.security.MessageDigest
import java.util.UUID

/**
 * A show's identity on every device (schema/README.md, "Show id").
 *
 * The feed's `<podcast:guid>` when it holds a UUID; otherwise the UUIDv5 that the
 * podcast:guid specification derives from the feed URL, so a show keeps its id
 * when its feed moves.
 */
@JvmInline
value class PodcastId private constructor(
    val value: String,
) {
    override fun toString(): String = value

    companion object {
        /** The "podcast" namespace from the podcast:guid specification. */
        val NAMESPACE: UUID = UUID.fromString("ead4c236-bf58-58c6-a2c6-a6b28d128cb6")

        private val SCHEME = Regex("^[A-Za-z][A-Za-z0-9+.-]*://")
        private val UUID_TEXT =
            Regex("^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$")

        /**
         * The id for a show with feed [feedUrl] and, if the feed has one, the text of its
         * `<podcast:guid>` ([feedGuid]). A guid that is not a UUID is ignored.
         */
        fun of(
            feedUrl: String,
            feedGuid: String? = null,
        ): PodcastId {
            val guid = feedGuid?.trim()
            if (guid != null && UUID_TEXT.matches(guid)) return PodcastId(guid.lowercase())
            return PodcastId(uuid5(NAMESPACE, seed(feedUrl)).toString())
        }

        /** What the spec hashes: the URL without scheme or trailing slashes; nothing else changes. */
        internal fun seed(feedUrl: String): String = feedUrl.trim().replaceFirst(SCHEME, "").trimEnd('/')

        /** RFC 9562 UUID version 5: SHA-1 of namespace + name, with version and variant bits set. */
        internal fun uuid5(
            namespace: UUID,
            name: String,
        ): UUID {
            val sha1 = MessageDigest.getInstance("SHA-1")
            sha1.update(namespace.toBytes())
            sha1.update(name.toByteArray(Charsets.UTF_8))
            val hash = sha1.digest().copyOf(16)
            hash[6] = ((hash[6].toInt() and 0x0f) or 0x50).toByte() // version 5
            hash[8] = ((hash[8].toInt() and 0x3f) or 0x80).toByte() // RFC 4122 variant
            return hash.toUuid()
        }

        private fun UUID.toBytes(): ByteArray =
            ByteArray(16).also { bytes ->
                for (i in 0 until 8) bytes[i] = (mostSignificantBits ushr (56 - 8 * i)).toByte()
                for (i in 0 until 8) bytes[8 + i] = (leastSignificantBits ushr (56 - 8 * i)).toByte()
            }

        private fun ByteArray.toUuid(): UUID {
            var most = 0L
            var least = 0L
            for (i in 0 until 8) most = (most shl 8) or (this[i].toLong() and 0xff)
            for (i in 8 until 16) least = (least shl 8) or (this[i].toLong() and 0xff)
            return UUID(most, least)
        }
    }
}
