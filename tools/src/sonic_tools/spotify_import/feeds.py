"""Fetching feeds for the Spotify import, read with the reference feed reader.

The import needs only a little of each feed: the show's title and id, and for
each item its key, title, date, enclosure and duration. Reading goes through
``sonic_tools.feeds.reader``, the same rules the apps are held to, so an
episode matched here has the key the apps will give it.
"""

from __future__ import annotations

import logging
from dataclasses import dataclass
from datetime import datetime

import httpx

from sonic_tools.feeds import values
from sonic_tools.feeds.reader import FeedReadError, read_feed

log = logging.getLogger(__name__)


class FeedError(RuntimeError):
    """A feed could not be fetched or read."""


@dataclass(frozen=True)
class FeedItem:
    #: The contract's episode key: the guid, or the enclosure URL without one.
    guid: str
    title: str
    published: datetime | None
    enclosure_url: str | None
    duration_sec: int | None


@dataclass(frozen=True)
class Feed:
    url: str
    title: str
    podcast_guid: str | None
    items: list[FeedItem]


def parse_duration(value: str) -> int | None:
    """``itunes:duration`` in whole seconds (the reference reader's rule)."""
    return values.duration_seconds(value)


def parse_date(value: str) -> datetime | None:
    """A ``pubDate`` as an aware UTC datetime (the reference reader's rule)."""
    return values.feed_date(value)


def parse_feed(url: str, data: bytes) -> Feed:
    """Read a feed downloaded from ``url``; raises ``FeedError`` if it is not one."""
    try:
        feed = read_feed(data, url)
    except FeedReadError as error:
        raise FeedError(f"{url}: {error}") from error
    return Feed(
        url=url,
        title=feed.title or "",
        podcast_guid=feed.podcast_guid,
        items=[
            FeedItem(
                guid=item.key,
                title=item.title or "",
                published=item.published_at,
                enclosure_url=item.enclosure.url if item.enclosure else None,
                duration_sec=item.duration_sec,
            )
            for item in feed.items
        ],
    )


def fetch_feed(http: httpx.Client, url: str) -> Feed:
    """Download and read a feed. Redirects are followed; the final URL is kept."""
    try:
        response = http.get(url, follow_redirects=True)
        response.raise_for_status()
    except httpx.HTTPError as error:
        raise FeedError(f"{url}: {error}") from error
    final_url = str(response.url)
    if final_url != url:
        log.info("feed moved: %s -> %s", url, final_url)
    feed = parse_feed(final_url, response.content)
    log.debug("feed %s: %d items", final_url, len(feed.items))
    return feed
