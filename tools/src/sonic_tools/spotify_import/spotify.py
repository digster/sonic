"""The two Spotify Web API calls the import needs, both still offered to
Personal-tier (formerly Development Mode) apps as of December 2026:

* ``GET /v1/me/shows``: shows saved in the user's library (followed shows).
* ``GET /v1/me/episodes``: episodes saved in the user's library.

Both page with ``limit`` (at most 50) and a ``next`` URL. A show's
``publisher`` was withdrawn in February 2026 and restored for the Personal tier
in December 2026, so it is treated as optional.
"""

from __future__ import annotations

import logging
import time
from collections.abc import Callable, Iterator
from dataclasses import dataclass
from datetime import date
from typing import Any

import httpx

log = logging.getLogger(__name__)

API = "https://api.spotify.com/v1"
PAGE_SIZE = 50
MAX_RETRIES = 5


class SpotifyError(RuntimeError):
    """The Spotify API refused a request."""


@dataclass(frozen=True)
class SpotifyShow:
    id: str
    name: str
    publisher: str | None
    url: str | None


@dataclass(frozen=True)
class SpotifyEpisode:
    id: str
    name: str
    #: The release date, when Spotify gives it to the day; else ``None``.
    release_date: date | None
    duration_ms: int | None
    show: SpotifyShow
    url: str | None


def _show(raw: dict[str, Any]) -> SpotifyShow:
    return SpotifyShow(
        id=raw["id"],
        name=raw.get("name") or "",
        publisher=raw.get("publisher") or None,
        url=(raw.get("external_urls") or {}).get("spotify"),
    )


def _release_date(raw: dict[str, Any]) -> date | None:
    if raw.get("release_date_precision", "day") != "day" or not raw.get("release_date"):
        return None
    try:
        return date.fromisoformat(raw["release_date"])
    except ValueError:
        return None


def _episode(raw: dict[str, Any]) -> SpotifyEpisode:
    return SpotifyEpisode(
        id=raw["id"],
        name=raw.get("name") or "",
        release_date=_release_date(raw),
        duration_ms=raw.get("duration_ms"),
        show=_show(raw["show"]),
        url=(raw.get("external_urls") or {}).get("spotify"),
    )


class SpotifyClient:
    """A thin, read-only client for the user's library."""

    def __init__(
        self,
        http: httpx.Client,
        token: str,
        *,
        sleep: Callable[[float], None] = time.sleep,
    ) -> None:
        self._http = http
        self._headers = {"Authorization": f"Bearer {token}"}
        self._sleep = sleep

    def _get(self, url: str, params: dict[str, Any] | None = None) -> dict[str, Any]:
        """GET with retries on rate limits (429) and server errors (5xx)."""
        for attempt in range(1, MAX_RETRIES + 1):
            response = self._http.get(url, params=params, headers=self._headers)
            if response.status_code == httpx.codes.OK:
                return response.json()
            if response.status_code == httpx.codes.UNAUTHORIZED:
                raise SpotifyError("Spotify rejected the access token (401); sign in again")
            if response.status_code == httpx.codes.FORBIDDEN:
                raise SpotifyError(
                    "Spotify refused access (403). Check that the app's tier allows this "
                    "endpoint and that your account is added as a user of the app."
                )
            retryable = response.status_code == httpx.codes.TOO_MANY_REQUESTS
            retryable |= response.status_code >= httpx.codes.INTERNAL_SERVER_ERROR
            if not retryable or attempt == MAX_RETRIES:
                break
            wait = float(response.headers.get("Retry-After", 2**attempt))
            log.warning("Spotify answered %s; retrying in %.0fs", response.status_code, wait)
            self._sleep(wait)
        raise SpotifyError(f"Spotify request failed ({response.status_code}): {url}")

    def _pages(self, path: str) -> Iterator[dict[str, Any]]:
        url: str | None = f"{API}{path}"
        params: dict[str, Any] | None = {"limit": PAGE_SIZE, "offset": 0}
        while url:
            page = self._get(url, params)
            yield from page.get("items", [])
            url, params = page.get("next"), None  # next already carries the query

    def saved_shows(self) -> list[SpotifyShow]:
        shows = [_show(item["show"]) for item in self._pages("/me/shows") if item.get("show")]
        log.info("Spotify: %d followed shows", len(shows))
        return shows

    def saved_episodes(self) -> list[SpotifyEpisode]:
        """Saved episodes, most recently saved first (Spotify's order)."""
        episodes = [
            _episode(item["episode"])
            for item in self._pages("/me/episodes")
            # Episodes that are no longer available come back as null.
            if item.get("episode") and item["episode"].get("show")
        ]
        log.info("Spotify: %d saved episodes", len(episodes))
        return episodes
