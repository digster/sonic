"""Finding a show's RSS feed through the iTunes Search API (no key needed).

Apple asks clients to stay around 20 requests a minute, so calls are spaced
out and each search term is asked once per run. Answers are read by the shared
rules of ``fixtures/directory/README.md`` (:func:`sonic_tools.discovery.read_directory`),
which the apps' search follows too.
"""

from __future__ import annotations

import logging
import time
from collections.abc import Callable
from dataclasses import dataclass

import httpx

from sonic_tools.discovery import read_directory

log = logging.getLogger(__name__)

SEARCH_URL = "https://itunes.apple.com/search"


@dataclass(frozen=True)
class DirectoryShow:
    itunes_id: int
    title: str
    author: str
    feed_url: str
    artwork_url: str | None = None
    episode_count: int | None = None
    genre: str | None = None


class DirectoryError(httpx.HTTPError):
    """The directory answered with something that is not a directory answer."""


class ItunesDirectory:
    def __init__(
        self,
        http: httpx.Client,
        *,
        country: str = "US",
        min_interval: float = 3.0,
        clock: Callable[[], float] = time.monotonic,
        sleep: Callable[[float], None] = time.sleep,
    ) -> None:
        self._http = http
        self._country = country
        self._min_interval = min_interval
        self._clock = clock
        self._sleep = sleep
        self._last_call: float | None = None
        self._cache: dict[str, list[DirectoryShow]] = {}

    def _throttle(self) -> None:
        if self._last_call is not None:
            wait = self._min_interval - (self._clock() - self._last_call)
            if wait > 0:
                self._sleep(wait)
        self._last_call = self._clock()

    def search(self, term: str, limit: int = 10) -> list[DirectoryShow]:
        """Podcasts matching ``term``: only results with an id and a web feed, once each."""
        key = term.casefold().strip()
        if key in self._cache:
            return self._cache[key]
        self._throttle()
        response = self._http.get(
            SEARCH_URL,
            params={
                "media": "podcast",
                "entity": "podcast",
                "term": term,
                "limit": limit,
                "country": self._country,
            },
        )
        response.raise_for_status()
        answer = read_directory(response.content)
        if "error" in answer:
            raise DirectoryError(f"the directory's answer could not be read ({answer['error']})")
        results = [
            DirectoryShow(
                itunes_id=show["id"],
                title=show["title"] or "",
                author=show["author"] or "",
                feed_url=show["feedUrl"],
                artwork_url=show["artworkUrl"],
                episode_count=show["episodeCount"],
                genre=show["genre"],
            )
            for show in answer["shows"]
        ]
        log.debug("iTunes search %r: %d results", term, len(results))
        self._cache[key] = results
        return results
