"""Finding a show's RSS feed through the iTunes Search API (no key needed).

Apple asks clients to stay around 20 requests a minute, so calls are spaced
out and each search term is asked once per run.
"""

from __future__ import annotations

import logging
import time
from collections.abc import Callable
from dataclasses import dataclass

import httpx

log = logging.getLogger(__name__)

SEARCH_URL = "https://itunes.apple.com/search"


@dataclass(frozen=True)
class DirectoryShow:
    itunes_id: int
    title: str
    author: str
    feed_url: str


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
        """Podcasts matching ``term``; only results that carry a feed URL."""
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
        results = [
            DirectoryShow(
                itunes_id=int(raw["collectionId"]),
                title=raw.get("collectionName") or "",
                author=raw.get("artistName") or "",
                feed_url=raw["feedUrl"],
            )
            for raw in response.json().get("results", [])
            if raw.get("feedUrl") and raw.get("collectionId")
        ]
        log.debug("iTunes search %r: %d results", term, len(results))
        self._cache[key] = results
        return results
