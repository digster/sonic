package io.github.digster.sonic.core.directory

import okhttp3.HttpUrl.Companion.toHttpUrl
import java.util.logging.Logger

/** Fetches Spotify show and episode pages, to read the show's name from them. */
fun interface SpotifyPages {
    /** The page of a Spotify show or episode. */
    suspend fun page(
        link: SpotifyPage.Link,
        id: String,
    ): String
}

/** Reads Spotify's public pages over the web, in English, so the description starts with "Podcast". */
class WebSpotifyPages(
    private val web: WebClient = OkHttpWebClient(),
) : SpotifyPages {
    override suspend fun page(
        link: SpotifyPage.Link,
        id: String,
    ): String {
        val kind = if (link == SpotifyPage.Link.SHOW) "show" else "episode"
        val url = "https://open.spotify.com/$kind/$id".toHttpUrl()
        val response = web.get(url, mapOf("Accept-Language" to "en", "Accept" to "text/html"), MAX_BYTES)
        return when (response.status) {
            in 200..299 -> response.body.toString(Charsets.UTF_8)

            404 -> throw DirectoryException(DirectoryException.Kind.FAILED, "Spotify has no $kind at that link.")

            429, 503 -> throw DirectoryException(
                DirectoryException.Kind.BUSY,
                "Spotify is busy. Try again in a minute.",
            )

            else -> throw DirectoryException(DirectoryException.Kind.FAILED, "Spotify answered ${response.status}.")
        }
    }

    private companion object {
        /** A show page is about 400 KB; far more is not one. */
        const val MAX_BYTES = 4 shl 20
    }
}

/** What search found for one input. */
sealed interface SearchOutcome {
    /** Where a list of shows came from, so the screen can say so. */
    sealed interface Origin {
        /** A search for these words. */
        data class Search(
            val terms: String,
        ) : Origin

        /** The show an Apple Podcasts link points at. */
        data object AppleLink : Origin

        /** A search for the show a Spotify page named. */
        data class Spotify(
            val name: SpotifyShowName,
        ) : Origin
    }

    /** Nothing to search for yet (empty, or too short to be worth asking). */
    data object Nothing : SearchOutcome

    /** Shows to choose from, best first; possibly none. */
    data class Shows(
        val shows: List<DirectoryShow>,
        val origin: Origin,
    ) : SearchOutcome

    /** A feed address, to follow or preview as it is. */
    data class Feed(
        val url: String,
    ) : SearchOutcome

    /** The input cannot lead to a show; [reason] says why. */
    data class Unusable(
        val reason: String,
    ) : SearchOutcome
}

/**
 * Turns what the search field holds into shows: asks the directory for words,
 * looks up an Apple Podcasts link's show, reads a Spotify page for the show's
 * name and searches for that, and passes a feed address through.
 */
class ShowFinder(
    private val directory: PodcastDirectory = ItunesDirectory(),
    private val spotify: SpotifyPages = WebSpotifyPages(),
) {
    /** What [input] leads to; throws [DirectoryException] when an answer could not be had. */
    suspend fun find(input: SearchInput): SearchOutcome =
        when (input) {
            SearchInput.Empty -> {
                SearchOutcome.Nothing
            }

            is SearchInput.Terms -> {
                if (input.text.codePointCount(0, input.text.length) < MINIMUM_TERMS) {
                    SearchOutcome.Nothing
                } else {
                    SearchOutcome.Shows(directory.search(input.text), SearchOutcome.Origin.Search(input.text))
                }
            }

            is SearchInput.Feed -> {
                SearchOutcome.Feed(input.url)
            }

            is SearchInput.Apple -> {
                directory.lookup(input.id)?.let { SearchOutcome.Shows(listOf(it), SearchOutcome.Origin.AppleLink) }
                    ?: SearchOutcome.Unusable(
                        "This show has no public feed, so Sonic cannot follow it. Some shows, such as " +
                            "subscription shows, are only on Apple Podcasts.",
                    )
            }

            is SearchInput.SpotifyShow -> {
                spotifyShows(SpotifyPage.Link.SHOW, input.id)
            }

            is SearchInput.SpotifyEpisode -> {
                spotifyShows(SpotifyPage.Link.EPISODE, input.id)
            }

            is SearchInput.Unsupported -> {
                SearchOutcome.Unusable(
                    when (input.service) {
                        SearchInput.Service.APPLE -> {
                            "This Apple Podcasts link is not a show. Copy the link of the show itself."
                        }

                        SearchInput.Service.SPOTIFY -> {
                            "Sonic can read links to Spotify shows and episodes. Open this link in a browser and " +
                                "copy the address it ends at."
                        }

                        null -> {
                            "That is not a web address Sonic can read."
                        }
                    },
                )
            }
        }

    /** Spotify shares no feeds: read the show's name from its page and search for it. */
    private suspend fun spotifyShows(
        link: SpotifyPage.Link,
        id: String,
    ): SearchOutcome {
        val name =
            SpotifyPage.read(spotify.page(link, id), link) ?: run {
                log.warning("a Spotify ${link.key} page named no show")
                return SearchOutcome.Unusable("Spotify’s page did not name the show. Search for it by name instead.")
            }
        return SearchOutcome.Shows(directory.search(name.title), SearchOutcome.Origin.Spotify(name))
    }

    companion object {
        /** Words shorter than this (in characters) are not searched for. */
        const val MINIMUM_TERMS = 2

        private val log: Logger = Logger.getLogger("sonic.search")
    }
}
