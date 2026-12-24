package io.github.digster.sonic.core.sync

import io.github.digster.sonic.core.sync.json.JsonObject

/**
 * The eight kinds of file in the Drive folder and how each is laid out: its
 * collections, record keys, sort order and timestamp fields. Mirrors
 * `tools/src/sonic_tools/kinds.py`.
 */
enum class Kind(
    val wireName: String,
    /** The array holding the records, e.g. `podcasts`. */
    val records: String,
    /** The array of removal markers; null for the add-only history. */
    val removed: String?,
    /** Fields that identify a record (and its marker). */
    val keyFields: List<String>,
    /** The field that orders changes: newest wins. For history, the start time. */
    val timeField: String,
    /** Known timestamp fields inside a record (and inside playlist items). */
    val recordTimestamps: Set<String>,
) {
    SUBSCRIPTIONS(
        "subscriptions",
        "podcasts",
        "removed",
        listOf("id"),
        "changedAt",
        setOf("changedAt", "subscribedAt"),
    ),
    SAVED(
        "saved",
        "episodes",
        "removed",
        listOf("podcastId", "episodeGuid"),
        "changedAt",
        setOf("changedAt", "savedAt", "publishedAt"),
    ),
    PROGRESS("progress", "episodes", "removed", listOf("podcastId", "episodeGuid"), "changedAt", setOf("changedAt")),
    PLAYLISTS(
        "playlists",
        "playlists",
        "removed",
        listOf("id"),
        "changedAt",
        setOf("changedAt", "createdAt", "publishedAt"),
    ),
    BOOKMARKS(
        "bookmarks",
        "bookmarks",
        "removed",
        listOf("id"),
        "changedAt",
        setOf("changedAt", "createdAt", "publishedAt"),
    ),

    /** What Sonic on the Mac made of episodes by listening to them. */
    DIGESTS("digests", "digests", "removed", listOf("podcastId", "episodeGuid"), "changedAt", setOf("changedAt")),

    /** One episode's transcript, made by Sonic on the Mac: a file for each. */
    TRANSCRIPTS(
        "transcripts",
        "episodes",
        "removed",
        listOf("podcastId", "episodeGuid"),
        "changedAt",
        setOf("changedAt"),
    ),
    HISTORY("history", "entries", null, listOf("id"), "startedAt", setOf("startedAt")),
    ;

    /** Keyed files merge record by record; the history file is add-only. */
    val keyed: Boolean get() = removed != null

    /** Top-level fields the contract knows; any other is kept as an unknown field. */
    val knownTopLevel: Set<String>
        get() =
            buildSet {
                addAll(listOf("schemaVersion", "updatedAt", "generatedBy", records))
                removed?.let(::add)
                if (this@Kind == HISTORY) add("year")
            }

    /** A record's (or marker's) key, or null if a key field is missing or not a string. */
    fun key(record: JsonObject): List<String>? = keyFields.map { record.string(it) ?: return null }

    /** The canonical order of the records array (history: start time, then id). */
    fun sortKey(record: JsonObject): List<String>? =
        if (this == HISTORY) {
            listOf(record.string("startedAt") ?: return null, record.string("id") ?: return null)
        } else {
            key(record)
        }

    companion object {
        /**
         * The files that a sync merges whole, each with its one name. History has a file
         * for each year, and a transcript's is fetched when it is opened.
         */
        val MERGED: List<Kind> = entries.filter { it.keyed && it != TRANSCRIPTS }

        private val FILE_NAME =
            Regex("^(subscriptions|saved|progress|playlists|bookmarks|digests|transcripts|history)(?:[-.].*)?$")

        fun fromWireName(name: String): Kind = entries.first { it.wireName == name }

        /** The kind of a file from its name: `history-2026.json` is history. */
        fun fromFileName(name: String): Kind? = FILE_NAME.matchEntire(name)?.let { fromWireName(it.groupValues[1]) }
    }
}
