package io.github.digster.sonic.core.data.transcripts

import io.github.digster.sonic.core.feed.Transcript
import io.github.digster.sonic.core.model.asciiLowercase
import io.github.digster.sonic.core.model.collapseWhiteSpace
import io.github.digster.sonic.core.model.trimWhiteSpace
import io.github.digster.sonic.core.sync.json.JsonArray
import io.github.digster.sonic.core.sync.json.JsonNumber
import io.github.digster.sonic.core.sync.json.JsonObject
import io.github.digster.sonic.core.sync.json.JsonSyntaxException
import io.github.digster.sonic.core.sync.json.JsonValue
import io.github.digster.sonic.core.sync.json.StrictJsonParser
import kotlin.math.roundToLong

/** A paragraph of a transcript. */
data class TranscriptParagraph(
    /** Where it starts in the episode; null in a transcript without times. */
    val startMs: Long?,
    val speaker: String?,
    val text: String,
)

/** The paragraph being said at [positionMs]; null before the first, and in a transcript without times. */
fun List<TranscriptParagraph>.indexAt(positionMs: Long): Int? =
    indexOfLast { it.startMs != null && it.startMs <= positionMs }.takeIf { it >= 0 }

/**
 * Reads the transcripts that feeds name: which of an episode's files to take, and
 * what any of them says. The rules and their cases are shared with the Mac
 * (fixtures/transcripts).
 */
object TranscriptReader {
    /** The one of an episode's transcripts to read; null when it has none. */
    fun choose(transcripts: List<Transcript>): String? = transcripts.minByOrNull(::rank)?.url

    private fun rank(transcript: Transcript): Int =
        when (
            transcript.type
                ?.substringBefore(';')
                ?.trimWhiteSpace()
                ?.asciiLowercase()
        ) {
            "text/vtt" -> {
                1
            }

            "application/srt", "application/x-subrip", "text/srt" -> {
                2
            }

            "application/json" -> {
                3
            }

            "text/html" -> {
                4
            }

            "text/plain" -> {
                5
            }

            else -> {
                val path =
                    transcript.url
                        .substringBefore('#')
                        .substringBefore('?')
                        .substringAfter("://")
                val name = path.substringAfter('/', "").substringAfterLast('/')
                when (name.substringAfterLast('.', "").asciiLowercase()) {
                    "vtt" -> 1
                    "srt" -> 2
                    "json" -> 3
                    "html", "htm" -> 4
                    "txt" -> 5
                    else -> 6
                }
            }
        }

    /** What [text] says, whatever kind of file it is; null when it is no transcript. */
    fun read(text: String): List<TranscriptParagraph>? {
        val content = text.removePrefix("\uFEFF")
        val start = content.trimWhiteSpace()
        val json =
            if (start.startsWith('{') || start.startsWith('[')) {
                try {
                    StrictJsonParser.parse(start)
                } catch (_: JsonSyntaxException) {
                    null // "[Music]" starts plain text too
                }
            } else {
                null
            }
        val units =
            when {
                start.startsWith("WEBVTT") -> cues(lines(content))
                json != null -> segments(json)
                lines(content).any { TIMING.matchEntire(it) != null } -> cues(lines(content))
                start.startsWith('<') -> TranscriptHtml.units(start)
                else -> plain(lines(content))
            }
        return paragraphs(spoken(units)).ifEmpty { null }
    }

    /** A text with maybe a start and a speaker, before they are put together. */
    internal data class Piece(
        val startMs: Long?,
        val speaker: String?,
        val text: String,
    )

    private const val TIME = """(?:([0-9]+):)?([0-9]{1,2}):([0-9]{2})(?:[.,]([0-9]{1,3}))?"""
    private val ONLY_TIME = Regex("""[\[(]?$TIME[\])]?""")
    private val TIMING = Regex("""\s*$TIME\s*-->\s*$TIME(?:\s.*)?""")

    private fun millis(match: MatchResult): Long? {
        val (hours, minutes, seconds, fraction) = match.destructured
        // An absurd number of hours is no time.
        val h = if (hours.isEmpty()) 0 else hours.toLongOrNull()?.takeIf { it < 1000 } ?: return null
        return ((h * 60 + minutes.toLong()) * 60 + seconds.toLong()) * 1000 + fraction.padEnd(3, '0').toLong()
    }

    /** A time standing alone, such as `0:07` or `[00:10]`. */
    internal fun time(text: String): Long? = ONLY_TIME.matchEntire(text.trimWhiteSpace())?.let(::millis)

    private fun lines(text: String): List<String> = text.replace("\r\n", "\n").replace('\r', '\n').split('\n')

    private fun cues(lines: List<String>): List<Piece> {
        val units = mutableListOf<Piece>()
        var start: Long? = null
        val text = mutableListOf<String>()

        fun end() {
            if (start != null && text.isNotEmpty()) units += cue(start, text.joinToString(" "))
            start = null
            text.clear()
        }
        for (line in lines) {
            val timing = TIMING.matchEntire(line)
            when {
                timing != null -> {
                    end()
                    start = millis(timing)
                }

                line.trimWhiteSpace().isEmpty() -> {
                    end()
                }

                start != null -> {
                    text += line
                }
            }
        }
        end()
        return units
    }

    private val VOICE = Regex("""<v(?:\.[^\s>]*)?\s+([^>]*)>""")
    private val TAG = Regex("""<[A-Za-z0-9/][^>]*>""")

    private fun cue(
        startMs: Long?,
        text: String,
    ): Piece {
        val voice = VOICE.find(text)?.groupValues?.get(1)
        return Piece(startMs, voice?.let(::clean), clean(text.replace(TAG, "")))
    }

    private fun segments(root: JsonValue): List<Piece> {
        val items = (root as? JsonArray)?.items ?: (root as? JsonObject)?.array("segments") ?: return emptyList()
        return items.mapNotNull { item ->
            val segment = item as? JsonObject ?: return@mapNotNull null
            val text = segment.string("body") ?: segment.string("text") ?: return@mapNotNull null
            val start = (segment["startTime"] as? JsonNumber ?: segment["start"] as? JsonNumber)?.double
            Piece(
                start?.takeIf { it >= 0 && it < MAX_SECONDS }?.let { (it * 1000).roundToLong() },
                segment.string("speaker")?.collapseWhiteSpace(),
                text.collapseWhiteSpace(),
            )
        }
    }

    private const val MAX_SECONDS = 3_600_000.0

    private fun plain(lines: List<String>): List<Piece> {
        val inBlocks = lines.dropWhile(::blank).dropLastWhile(::blank).any(::blank)
        val units = mutableListOf<Piece>()
        var start: Long? = null
        val text = mutableListOf<String>()

        fun end() {
            if (text.isEmpty()) return
            units += Piece(start, null, clean(text.joinToString(" ")))
            start = null
            text.clear()
        }
        for (line in lines) {
            val time = time(line)
            when {
                time != null -> {
                    end()
                    start = time
                }

                blank(line) -> {
                    end()
                }

                else -> {
                    text += line
                    if (!inBlocks) end()
                }
            }
        }
        end()
        return units
    }

    private fun blank(line: String) = line.trimWhiteSpace().isEmpty()

    // Who speaks

    private fun spoken(units: List<Piece>): List<Piece> {
        val named =
            units.map {
                it.copy(
                    speaker =
                        it.speaker
                            ?.removeSuffix(":")
                            ?.trimWhiteSpace()
                            ?.ifEmpty { null },
                )
            }
        val seen =
            named
                .filter { it.speaker == null }
                .mapNotNull { prefix(it.text) }
                .groupingBy { it }
                .eachCount()
        var speaker: String? = null
        return named
            .map { unit ->
                val prefix = if (unit.speaker == null) prefix(unit.text)?.takeIf { seen.getValue(it) > 1 } else null
                speaker = unit.speaker ?: prefix ?: speaker
                val text = if (prefix == null) unit.text else unit.text.drop(prefix.length + 1).trimWhiteSpace()
                unit.copy(speaker = speaker, text = text)
            }.filter { it.text.isNotEmpty() }
    }

    /** What may be a speaker's name at the start of [text]. */
    private fun prefix(text: String): String? {
        val colon = text.indexOf(':')
        if (colon <= 0 || (colon + 1 < text.length && text[colon + 1] != ' ')) return null
        val name = text.substring(0, colon)
        if (name.codePointCount(0, name.length) > MAX_NAME_LENGTH) return null
        val words = name.split(' ')
        val fits =
            words.size <= MAX_NAME_WORDS &&
                words.withIndex().all { (index, word) ->
                    word.isNotEmpty() && (capital(word) || (index > 0 && word[0] in '0'..'9'))
                }
        return name.takeIf { fits }
    }

    private fun capital(word: String) =
        when (Character.getType(word.codePointAt(0)).toByte()) {
            Character.UPPERCASE_LETTER, Character.TITLECASE_LETTER -> true
            else -> false
        }

    private const val MAX_NAME_LENGTH = 40
    private const val MAX_NAME_WORDS = 4

    // Paragraphs

    private fun paragraphs(units: List<Piece>): List<TranscriptParagraph> {
        val out = mutableListOf<TranscriptParagraph>()
        val text = StringBuilder()
        var open: Piece? = null
        var length = 0

        fun close() {
            open?.let { out += TranscriptParagraph(it.startMs, it.speaker, text.toString()) }
            text.clear()
            length = 0
        }
        for (unit in units) {
            val first = open
            val joins =
                first != null &&
                    first.startMs != null &&
                    unit.startMs != null &&
                    first.speaker == unit.speaker &&
                    length < LONGEST &&
                    !(length >= LONG && endsSentence(text))
            if (!joins) {
                close()
                open = unit
            } else if (unit.text[0] !in UNSPACED) {
                text.append(' ')
                length++
            }
            text.append(unit.text)
            length += unit.text.codePointCount(0, unit.text.length)
        }
        close()
        return out
    }

    private const val LONG = 200
    private const val LONGEST = 600
    private const val UNSPACED = ",.!?;:…"
    private const val SENTENCE_ENDS = ".!?…"
    private const val CLOSING = "\"'”’»)]"

    private fun endsSentence(text: CharSequence): Boolean {
        val end = text.trimEnd { it in CLOSING }
        return end.isNotEmpty() && end.last() in SENTENCE_ENDS
    }

    // Text

    private val REFERENCE = Regex("""&(#[xX][0-9A-Fa-f]{1,8}|#[0-9]{1,8}|[a-z]+);""")
    private val NAMED =
        mapOf(
            "amp" to "&",
            "lt" to "<",
            "gt" to ">",
            "quot" to "\"",
            "apos" to "'",
            "nbsp" to "\u00A0",
            "lsquo" to "‘",
            "rsquo" to "’",
            "ldquo" to "“",
            "rdquo" to "”",
            "ndash" to "–",
            "mdash" to "—",
            "hellip" to "…",
        )

    /** Character references read, white space collapsed. */
    internal fun clean(text: String): String =
        REFERENCE
            .replace(text) { match -> Regex.escapeReplacement(character(match.groupValues[1]) ?: match.value) }
            .collapseWhiteSpace()

    private fun character(name: String): String? {
        if (!name.startsWith('#')) return NAMED[name]
        val digits = name.drop(1)
        val code = if (digits[0] in "xX") digits.drop(1).toLong(16) else digits.toLong()
        val valid = code in 1..0x10FFFF && code !in 0xD800..0xDFFF
        return if (valid) String(Character.toChars(code.toInt())) else "\uFFFD"
    }
}
