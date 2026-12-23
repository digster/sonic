package io.github.digster.sonic.core.data

import io.github.digster.sonic.core.feed.Funding
import io.github.digster.sonic.core.feed.Person
import io.github.digster.sonic.core.feed.Recommendation
import org.json.JSONArray
import org.json.JSONException
import org.json.JSONObject

/** Who is behind a show or in an episode, how to support it, and what the show recommends. */
data class Credits(
    val people: List<Person> = emptyList(),
    val funding: List<Funding> = emptyList(),
    val recommended: List<Recommendation> = emptyList(),
) {
    /** An episode's own people and links take the place of its show's (the namespace's rule). */
    fun orOf(show: Credits): Credits =
        copy(people = people.ifEmpty { show.people }, funding = funding.ifEmpty { show.funding })

    /** Sonic's own encoding, for the database; null when there is nothing. */
    fun encode(): String? {
        if (this == NONE) return null
        return JSONObject()
            .apply {
                putAll("p", people) {
                    put("n", it.name).put("r", it.role).putOpt("l", it.link).putOpt("i", it.imageUrl)
                }
                putAll("f", funding) { put("u", it.url).putOpt("t", it.text) }
                putAll("s", recommended) { put("u", it.feedUrl).putOpt("t", it.title) }
            }.toString()
    }

    companion object {
        val NONE = Credits()

        fun decode(json: String?): Credits {
            if (json == null) return NONE
            return try {
                val root = JSONObject(json)
                Credits(
                    root.all("p") {
                        Person(it.getString("n"), it.getString("r"), it.textOrNull("l"), it.textOrNull("i"))
                    },
                    root.all("f") { Funding(it.getString("u"), it.textOrNull("t")) },
                    root.all("s") { Recommendation(it.getString("u"), it.textOrNull("t")) },
                )
            } catch (_: JSONException) {
                NONE
            }
        }

        private fun <T> JSONObject.putAll(
            name: String,
            items: List<T>,
            write: JSONObject.(T) -> Unit,
        ) {
            if (items.isNotEmpty()) put(name, JSONArray(items.map { JSONObject().apply { write(it) } }))
        }

        private fun <T> JSONObject.all(
            name: String,
            read: (JSONObject) -> T,
        ): List<T> =
            optJSONArray(name)
                ?.let { array ->
                    List(array.length()) { read(array.getJSONObject(it)) }
                }.orEmpty()

        private fun JSONObject.textOrNull(name: String): String? = if (has(name)) getString(name) else null
    }
}
