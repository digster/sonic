"""A small RSS reader: just enough of a feed to match saved episodes.

The apps have their own full parsers, tested against ``fixtures/feeds``. This
one reads only the show's ``podcast:guid`` and title and, for each item, its
guid, title, date, enclosure and duration. XML is parsed with ``defusedxml``
because feeds come from the open internet.
"""

from __future__ import annotations

import logging
import re
from dataclasses import dataclass
from datetime import UTC, datetime
from email.utils import parsedate_to_datetime
from xml.etree.ElementTree import Element

import httpx
from defusedxml import ElementTree

log = logging.getLogger(__name__)

ITUNES_NS = "http://www.itunes.com/dtds/podcast-1.0.dtd"
PODCAST_NS = "https://podcastindex.org/namespace/1.0"


class FeedError(RuntimeError):
    """A feed could not be fetched or read."""


@dataclass(frozen=True)
class FeedItem:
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


def _text(element: Element | None) -> str:
    return (element.text or "").strip() if element is not None else ""


def parse_duration(value: str) -> int | None:
    """``itunes:duration`` as whole seconds: ``3600``, ``59:59`` or ``1:02:03``."""
    value = value.strip()
    if not value:
        return None
    if re.fullmatch(r"\d+(\.\d+)?", value):
        return int(float(value))
    if re.fullmatch(r"\d+(:\d{1,2}){1,2}", value):
        seconds = 0
        for part in value.split(":"):
            seconds = seconds * 60 + int(part)
        return seconds
    return None


def parse_date(value: str) -> datetime | None:
    """An RSS ``pubDate`` (RFC 2822) as an aware UTC datetime, or ``None``."""
    if not value:
        return None
    try:
        parsed = parsedate_to_datetime(value)
    except (TypeError, ValueError):
        return None
    if parsed.tzinfo is None:  # RFC 2822 "-0000" means UTC with unknown origin
        parsed = parsed.replace(tzinfo=UTC)
    return parsed.astimezone(UTC)


def _item(element: Element) -> FeedItem | None:
    enclosure = element.find("enclosure")
    enclosure_url = enclosure.get("url", "").strip() if enclosure is not None else ""
    # The contract's episode key: the guid, or the enclosure URL without one.
    guid = _text(element.find("guid")) or enclosure_url
    if not guid:
        return None
    return FeedItem(
        guid=guid,
        title=_text(element.find("title")),
        published=parse_date(_text(element.find("pubDate"))),
        enclosure_url=enclosure_url or None,
        duration_sec=parse_duration(_text(element.find(f"{{{ITUNES_NS}}}duration"))),
    )


def parse_feed(url: str, data: bytes) -> Feed:
    try:
        root = ElementTree.fromstring(data)
    except ElementTree.ParseError as error:
        raise FeedError(f"{url}: not well-formed XML ({error})") from error
    channel = root.find("channel")
    if channel is None:
        raise FeedError(f"{url}: no <channel>; not an RSS feed")
    items = [item for e in channel.findall("item") if (item := _item(e)) is not None]
    return Feed(
        url=url,
        title=_text(channel.find("title")),
        podcast_guid=_text(channel.find(f"{{{PODCAST_NS}}}guid")) or None,
        items=items,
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
