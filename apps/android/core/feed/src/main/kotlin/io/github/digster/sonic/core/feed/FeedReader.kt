package io.github.digster.sonic.core.feed

import io.github.digster.sonic.core.model.PodcastId
import io.github.digster.sonic.core.model.asciiLowercase
import java.time.Instant

data class Enclosure(
    val url: String,
    val type: String?,
    val length: Long?,
)

data class Transcript(
    val url: String,
    val type: String?,
    val language: String?,
    val rel: String?,
)

/** Someone behind a show or in an episode. */
data class Person(
    val name: String,
    /** Lowercase; `host` when the feed does not say. */
    val role: String,
    val link: String?,
    val imageUrl: String?,
)

/** A way to support a show. */
data class Funding(
    val url: String,
    /** What the publisher calls it. */
    val text: String?,
)

/** A show that another one recommends. */
data class Recommendation(
    val feedUrl: String,
    /** Real feeds rarely give it. */
    val title: String?,
)

data class FeedItem(
    /** The Drive contract's episodeGuid: the trimmed guid, else the enclosure URL. */
    val key: String,
    val guid: String?,
    val title: String?,
    val publishedAt: Instant?,
    val enclosure: Enclosure?,
    val durationSec: Long?,
    val season: Long?,
    val episode: Long?,
    val episodeType: String?,
    val explicit: Boolean?,
    val link: String?,
    val imageUrl: String?,
    val description: String?,
    val chaptersUrl: String?,
    val transcripts: List<Transcript>,
    /** In place of the show's, when there are any. */
    val people: List<Person> = emptyList(),
    val funding: List<Funding> = emptyList(),
)

data class SkippedItem(
    /** Position (from 0) among the channel's items. */
    val index: Int,
    /** `no-key` or `duplicate-key`. */
    val reason: String,
)

data class Feed(
    val id: PodcastId,
    val podcastGuid: String?,
    val title: String?,
    val author: String?,
    val description: String?,
    val link: String?,
    val imageUrl: String?,
    val language: String?,
    val explicit: Boolean?,
    val type: String?,
    val newFeedUrl: String?,
    val items: List<FeedItem>,
    val skipped: List<SkippedItem>,
    val people: List<Person> = emptyList(),
    val funding: List<Funding> = emptyList(),
    /** The shows it recommends. */
    val podroll: List<Recommendation> = emptyList(),
)

/**
 * Reads a podcast feed by the rules of fixtures/feeds/README.md. A port of
 * `tools/src/sonic_tools/feeds/reader.py`; the corpus in fixtures/feeds holds
 * both to the same output.
 *
 * Elements are matched by namespace URI (compared lowercased, without scheme
 * or trailing slashes), only direct children count, and the first match wins.
 */
object FeedReader {
    private const val ITUNES = "www.itunes.com/dtds/podcast-1.0.dtd"
    private const val PODCAST = "podcastindex.org/namespace/1.0"
    private const val PODCAST_LEGACY = "github.com/podcastindex-org/podcast-namespace/blob/main/docs/1.0.md"
    private const val CONTENT = "purl.org/rss/1.0/modules/content"

    private val RSS_NS = setOf("")
    private val ITUNES_NS = setOf(ITUNES)
    private val PODCAST_NS = setOf(PODCAST, PODCAST_LEGACY)
    private val CONTENT_NS = setOf(CONTENT)
    private val FEED_TYPES = setOf("episodic", "serial")
    private val EPISODE_TYPES = setOf("full", "trailer", "bonus")

    /**
     * Reads [data] as a feed. [feedUrl] is the address the owner follows; it gives
     * the show's id when the feed has no `podcast:guid`.
     *
     * @throws FeedReadException with kind `not-xml` or `not-rss`.
     */
    fun read(
        data: ByteArray,
        feedUrl: String,
    ): Feed {
        val root = FeedXml.parse(data)
        if (!root.isA(RSS_NS, "rss")) throw FeedReadException("not-rss", "the root element is ${root.name}, not rss")
        val channel = root.child(RSS_NS, "channel") ?: throw FeedReadException("not-rss", "rss has no channel")

        val items = mutableListOf<FeedItem>()
        val skipped = mutableListOf<SkippedItem>()
        val seen = HashSet<String>()
        channel.children(RSS_NS, "item").forEachIndexed { index, element ->
            val key = itemKey(element)
            when {
                key == null -> skipped += SkippedItem(index, "no-key")
                !seen.add(key) -> skipped += SkippedItem(index, "duplicate-key")
                else -> items += item(element, key)
            }
        }
        val guid = FeedValues.trim(channel.child(PODCAST_NS, "guid")?.text())
        return Feed(
            id = PodcastId.of(feedUrl, guid),
            podcastGuid = guid,
            title = channel.firstText(FeedValues::titleText, RSS_NS to "title"),
            author = channel.firstText(FeedValues::titleText, ITUNES_NS to "author", RSS_NS to "author"),
            description = channel.firstText(FeedValues::trim, RSS_NS to "description", ITUNES_NS to "summary"),
            link = FeedValues.httpUrl(channel.child(RSS_NS, "link")?.text()),
            imageUrl = channelImage(channel),
            language = FeedValues.line(channel.child(RSS_NS, "language")?.text()),
            explicit = FeedValues.explicitFlag(channel.child(ITUNES_NS, "explicit")?.text()),
            type = FeedValues.keyword(channel.child(ITUNES_NS, "type")?.text(), FEED_TYPES),
            newFeedUrl = FeedValues.httpUrl(channel.child(ITUNES_NS, "new-feed-url")?.text()),
            items = items,
            skipped = skipped,
            people = people(channel),
            funding = funding(channel),
            podroll = podroll(channel),
        )
    }

    private fun item(
        element: XmlElement,
        key: String,
    ): FeedItem =
        FeedItem(
            key = key,
            guid = FeedValues.trim(element.child(RSS_NS, "guid")?.text()),
            title = element.firstText(FeedValues::titleText, RSS_NS to "title", ITUNES_NS to "title"),
            publishedAt = FeedValues.feedDate(element.child(RSS_NS, "pubDate")?.text()),
            enclosure = enclosure(element),
            durationSec = FeedValues.durationSeconds(element.child(ITUNES_NS, "duration")?.text()),
            season = FeedValues.wholeNumber(element.child(ITUNES_NS, "season")?.text()),
            episode = FeedValues.wholeNumber(element.child(ITUNES_NS, "episode")?.text()),
            episodeType = FeedValues.keyword(element.child(ITUNES_NS, "episodeType")?.text(), EPISODE_TYPES),
            explicit = FeedValues.explicitFlag(element.child(ITUNES_NS, "explicit")?.text()),
            link = FeedValues.httpUrl(element.child(RSS_NS, "link")?.text()),
            imageUrl = FeedValues.httpUrl(element.child(ITUNES_NS, "image")?.attributes?.get("href")),
            description =
                element.firstText(
                    FeedValues::trim,
                    CONTENT_NS to "encoded",
                    RSS_NS to "description",
                    ITUNES_NS to "summary",
                ),
            chaptersUrl = FeedValues.httpUrl(element.child(PODCAST_NS, "chapters")?.attributes?.get("url")),
            transcripts =
                element.children(PODCAST_NS, "transcript").mapNotNull { transcript ->
                    val url = FeedValues.httpUrl(transcript.attributes["url"]) ?: return@mapNotNull null
                    Transcript(
                        url = url,
                        type = FeedValues.trim(transcript.attributes["type"]),
                        language = FeedValues.trim(transcript.attributes["language"]),
                        rel = FeedValues.trim(transcript.attributes["rel"]),
                    )
                },
            people = people(element),
            funding = funding(element),
        )

    private fun people(parent: XmlElement): List<Person> =
        parent
            .children(PODCAST_NS, "person")
            .mapNotNull { person ->
                Person(
                    name = FeedValues.titleText(person.text()) ?: return@mapNotNull null,
                    role = (FeedValues.line(person.attributes["role"]) ?: "host").asciiLowercase(),
                    link = FeedValues.httpUrl(person.attributes["href"]),
                    imageUrl = FeedValues.httpUrl(person.attributes["img"]),
                )
            }.distinct()

    private fun funding(parent: XmlElement): List<Funding> =
        parent
            .children(PODCAST_NS, "funding")
            .mapNotNull { funding ->
                val url = FeedValues.httpUrl(funding.attributes["url"]) ?: return@mapNotNull null
                Funding(url, FeedValues.titleText(funding.text()))
            }.distinctBy { it.url }

    /** Without a feed address there is nothing to open: the namespace's guids need a directory of them. */
    private fun podroll(channel: XmlElement): List<Recommendation> =
        channel
            .child(PODCAST_NS, "podroll")
            ?.children(PODCAST_NS, "remoteItem")
            .orEmpty()
            .filter { (FeedValues.trim(it.attributes["medium"]) ?: "podcast").asciiLowercase() == "podcast" }
            .mapNotNull { show ->
                val url = FeedValues.httpUrl(show.attributes["feedUrl"]) ?: return@mapNotNull null
                Recommendation(url, FeedValues.titleText(show.attributes["title"]))
            }.distinctBy { it.feedUrl }

    /** The first enclosure only: if its URL is unusable, the episode has none. */
    private fun enclosure(item: XmlElement): Enclosure? {
        val element = item.child(RSS_NS, "enclosure") ?: return null
        val url = FeedValues.httpUrl(element.attributes["url"]) ?: return null
        return Enclosure(
            url = url,
            type = FeedValues.trim(element.attributes["type"]),
            length = FeedValues.wholeNumber(element.attributes["length"], FeedValues.MAX_SAFE_INTEGER, zero = false),
        )
    }

    private fun itemKey(item: XmlElement): String? =
        FeedValues.trim(item.child(RSS_NS, "guid")?.text())
            ?: item.child(RSS_NS, "enclosure")?.let { FeedValues.httpUrl(it.attributes["url"]) }

    private fun channelImage(channel: XmlElement): String? =
        FeedValues.httpUrl(channel.child(ITUNES_NS, "image")?.attributes?.get("href"))
            ?: channel.child(RSS_NS, "image")?.let { FeedValues.httpUrl(it.child(RSS_NS, "url")?.text()) }

    // ----------------------------------------------------------------- element access

    /** The form in which namespace URIs are compared. */
    private fun namespaceKey(uri: String): String {
        var key = uri.lowercase()
        for (scheme in listOf("http://", "https://")) {
            if (key.startsWith(scheme)) {
                key = key.removePrefix(scheme)
                break
            }
        }
        return key.trimEnd('/')
    }

    private fun XmlElement.isA(
        namespaces: Set<String>,
        local: String,
    ): Boolean = name == local && namespaceKey(namespace) in namespaces

    private fun XmlElement.children(
        namespaces: Set<String>,
        local: String,
    ): List<XmlElement> = children.filterIsInstance<XmlElement>().filter { it.isA(namespaces, local) }

    private fun XmlElement.child(
        namespaces: Set<String>,
        local: String,
    ): XmlElement? = children.firstOrNull { it is XmlElement && it.isA(namespaces, local) } as XmlElement?

    /** The first source whose cleaned text is not null. */
    private fun XmlElement.firstText(
        clean: (String?) -> String?,
        vararg sources: Pair<Set<String>, String>,
    ): String? = sources.firstNotNullOfOrNull { (namespaces, local) -> clean(child(namespaces, local)?.text()) }
}
