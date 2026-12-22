"""The two Spotify Web API calls the import needs, both still offered to
Personal-tier (formerly Development Mode) apps as of December 2026:

* ``GET /v1/me/shows``: shows saved in the user's library (followed shows).
* ``GET /v1/me/episodes``: episodes saved in the user's library.

Both page with ``limit`` (at most 50) and a ``next`` URL. A show's
``publisher`` was withdrawn in February 2026 and restored for the Personal tier
in December 2026, so it is treated as optional.

How a page is read is a contract with the Mac app's import:
``fixtures/spotify-import/README.md``, "The library's pages".
"""

from __future__ import annotations

import logging
import re
import time
from collections.abc import Callable, Iterator
from dataclasses import dataclass
from datetime import date
from typing import Any, Literal

import httpx

from sonic_tools import canonical
from sonic_tools.discovery import trim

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
    show: SpotifyShow
    url: str | None


# --------------------------------------------------------------------------- reading pages

_DAY = re.compile(r"[0-9]{4}-[0-9]{2}-[0-9]{2}")


def _text(raw: dict[str, Any], key: str) -> str | None:
    """A string field, trimmed; missing, empty or of another type gives ``None``."""
    value = raw.get(key)
    return (trim(value) or None) if isinstance(value, str) else None


def _page_url(raw: dict[str, Any]) -> str | None:
    """The address of a show's or an episode's own page on Spotify."""
    urls = raw.get("external_urls")
    url = _text(urls, "spotify") if isinstance(urls, dict) else None
    return url if url and url.startswith("https://") else None


def _read_show(raw: Any) -> dict[str, Any] | None:
    if not isinstance(raw, dict) or not isinstance(raw.get("id"), str) or not raw["id"]:
        return None
    return {
        "id": raw["id"],
        "name": _text(raw, "name") or "",
        "publisher": _text(raw, "publisher"),
        "url": _page_url(raw),
    }


def _release_day(raw: dict[str, Any]) -> str | None:
    """The release date, only when it is a day that exists, written ``YYYY-MM-DD``."""
    value = raw.get("release_date")
    if raw.get("release_date_precision", "day") != "day" or not isinstance(value, str):
        return None
    if not _DAY.fullmatch(value):
        return None
    try:
        date.fromisoformat(value)
    except ValueError:
        return None
    return value


def _read_episode(raw: Any) -> dict[str, Any] | None:
    # Episodes that are no longer available can come back empty.
    if not isinstance(raw, dict) or not isinstance(raw.get("id"), str) or not raw["id"]:
        return None
    show = _read_show(raw.get("show"))
    if show is None:
        return None
    return {
        "id": raw["id"],
        "name": _text(raw, "name") or "",
        "releaseDate": _release_day(raw),
        "show": show,
        "url": _page_url(raw),
    }


def read_library_page(data: bytes, kind: Literal["shows", "episodes"]) -> dict[str, Any]:
    """One page of the library: its shows or episodes and the next page's address.

    Gives ``{kind: [...], "next": ...}`` or ``{"error": "not-json" | "not-page"}``.
    Items without what matching needs are left out, and so is a repeat of an id.
    """
    try:
        page = canonical.loads(data)
    except ValueError:
        return {"error": "not-json"}
    if not isinstance(page, dict) or not isinstance(page.get("items"), list):
        return {"error": "not-page"}
    following = page.get("next")
    # The next request carries the owner's token: it goes to Spotify's API or nowhere.
    if following is not None and not (
        isinstance(following, str) and following.startswith(f"{API}/")
    ):
        return {"error": "not-page"}
    read, field = (_read_show, "show") if kind == "shows" else (_read_episode, "episode")
    items: dict[str, dict[str, Any]] = {}
    for raw in page["items"]:
        item = read(raw.get(field)) if isinstance(raw, dict) else None
        if item is not None:
            items.setdefault(item["id"], item)
    return {kind: list(items.values()), "next": following}


def _show(item: dict[str, Any]) -> SpotifyShow:
    return SpotifyShow(item["id"], item["name"], item["publisher"], item["url"])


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

    def _get(self, url: str, params: dict[str, Any] | None = None) -> bytes:
        """GET with retries on rate limits (429) and server errors (5xx)."""
        for attempt in range(1, MAX_RETRIES + 1):
            response = self._http.get(url, params=params, headers=self._headers)
            if response.status_code == httpx.codes.OK:
                return response.content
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

    def _items(self, kind: Literal["shows", "episodes"]) -> Iterator[dict[str, Any]]:
        """Every item of the list, page after page, each id once."""
        url: str | None = f"{API}/me/{kind}"
        params: dict[str, Any] | None = {"limit": PAGE_SIZE, "offset": 0}
        seen: set[str] = set()
        while url:
            page = read_library_page(self._get(url, params), kind)
            if "error" in page:
                raise SpotifyError(f"Spotify's answer could not be read ({page['error']}): {url}")
            for item in page[kind]:
                if item["id"] not in seen:
                    seen.add(item["id"])
                    yield item
            url, params = page["next"], None  # next already carries the query

    def saved_shows(self) -> list[SpotifyShow]:
        shows = [_show(item) for item in self._items("shows")]
        log.info("Spotify: %d followed shows", len(shows))
        return shows

    def saved_episodes(self) -> list[SpotifyEpisode]:
        """Saved episodes, most recently saved first (Spotify's order)."""
        episodes = [
            SpotifyEpisode(
                id=item["id"],
                name=item["name"],
                release_date=(
                    date.fromisoformat(item["releaseDate"]) if item["releaseDate"] else None
                ),
                show=_show(item["show"]),
                url=item["url"],
            )
            for item in self._items("episodes")
        ]
        log.info("Spotify: %d saved episodes", len(episodes))
        return episodes
