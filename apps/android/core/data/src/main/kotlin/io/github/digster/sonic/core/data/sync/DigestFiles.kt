package io.github.digster.sonic.core.data.sync

import io.github.digster.sonic.core.data.db.DigestEntity
import io.github.digster.sonic.core.data.transcripts.TranscriptParagraph
import io.github.digster.sonic.core.model.Chapter
import io.github.digster.sonic.core.model.Chapters
import io.github.digster.sonic.core.model.EpisodeDigest
import io.github.digster.sonic.core.model.EpisodeRef
import io.github.digster.sonic.core.sync.Kind
import io.github.digster.sonic.core.sync.Outcome
import io.github.digster.sonic.core.sync.Validator
import io.github.digster.sonic.core.sync.json.CanonicalJson
import io.github.digster.sonic.core.sync.json.JsonBool
import io.github.digster.sonic.core.sync.json.JsonObject
import io.github.digster.sonic.core.sync.json.JsonString
import io.github.digster.sonic.core.sync.json.JsonSyntaxException
import io.github.digster.sonic.core.sync.json.StrictJsonParser
import java.security.MessageDigest

/**
 * Digests and the transcripts that come with them, as Drive has them
 * (schema/README.md, "Digests and transcripts"). The Mac makes them; the phone reads them.
 */
internal object DigestFiles {
    /** Where a transcript that Sonic made was read from: no feed names it. */
    const val MADE = "sonic:made"

    /**
     * The name of the file with an episode's transcript. A guid can be an address of any
     * length, so its hash stands in the name.
     */
    fun transcriptName(ref: EpisodeRef): String {
        val text = "${ref.podcastId}\n${ref.guid}"
        val hash = MessageDigest.getInstance("SHA-256").digest(text.toByteArray(Charsets.UTF_8))
        return "transcripts-${hash.take(16).joinToString("") { "%02x".format(it) }}.json"
    }

    /** What a transcript's file says of [ref]; null when it is none, or of another episode. */
    fun paragraphs(
        bytes: ByteArray,
        ref: EpisodeRef,
    ): List<TranscriptParagraph>? {
        val checked = Validator.validate(Kind.TRANSCRIPTS, bytes, null)
        if (checked.outcome != Outcome.VALID) return null
        val episode =
            objects(checked.document!!, "episodes").firstOrNull {
                it.string("podcastId") == ref.podcastId && it.string("episodeGuid") == ref.guid
            } ?: return null
        return objects(episode, "paragraphs").mapNotNull { paragraph ->
            paragraph.string("text")?.let { TranscriptParagraph(SyncRecords.long(paragraph, "startMs"), null, it) }
        }
    }

    fun entity(record: JsonObject) =
        DigestEntity(
            podcastId = record.string("podcastId")!!,
            episodeGuid = record.string("episodeGuid")!!,
            changedAt = SyncRecords.millis(record, "changedAt")!!,
            hasTranscript = (record["hasTranscript"] as? JsonBool)?.value ?: false,
            recordJson = CanonicalJson.write(record),
        )

    fun record(row: DigestEntity): JsonObject? =
        try {
            StrictJsonParser.parse(row.recordJson) as? JsonObject
        } catch (_: JsonSyntaxException) {
            null
        }

    fun digest(record: JsonObject): EpisodeDigest? {
        val audioMs = SyncRecords.long(record, "audioMs")?.takeIf { it > 0 } ?: return null
        return EpisodeDigest(
            audioMs = audioMs,
            summary = record.string("summary"),
            points = record.array("points").orEmpty().mapNotNull { (it as? JsonString)?.value },
            chapters =
                Chapters.tidy(
                    objects(record, "chapters").mapNotNull { chapter ->
                        SyncRecords.long(chapter, "startMs")?.let { Chapter(it, chapter.string("title")) }
                    },
                ),
            ads =
                objects(record, "ads")
                    .mapNotNull { ad ->
                        val start = SyncRecords.long(ad, "startMs") ?: return@mapNotNull null
                        val end = SyncRecords.long(ad, "endMs") ?: return@mapNotNull null
                        EpisodeDigest.Ad(start, end).takeIf { end > start }
                    }.sortedBy { it.startMs },
            hasTranscript = (record["hasTranscript"] as? JsonBool)?.value ?: false,
        )
    }

    private fun objects(
        record: JsonObject,
        name: String,
    ): List<JsonObject> = record.array(name).orEmpty().filterIsInstance<JsonObject>()
}
