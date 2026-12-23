"""The reference feed reader: RSS bytes in, a normalised feed out.

``fixtures/feeds/README.md`` states the rules in prose; this module is them
in code. In short:

* Bytes are decoded by the reader itself (``decode_feed``): byte-order mark,
  else the XML declaration's encoding, else UTF-8, strictly; then leading
  whitespace is dropped, line endings become LF and characters XML forbids
  are removed. A charset sent over HTTP is ignored.
* A document that is not well-formed XML, or that declares an internal DTD
  subset, fails with ``not-xml``. A well-formed one without ``<rss>`` and a
  ``<channel>`` fails with ``not-rss``.
* Elements are found by namespace URI, never by prefix. URIs match when they
  are equal after lowercasing, dropping ``http://`` or ``https://`` and
  dropping trailing slashes.
* Only direct children count (an ``<image><title>`` is not the show's title),
  and the first matching child wins.
* An element's text is all the character data inside it, CDATA included,
  child elements' text included, comments excluded.
* Each item gets a key: its trimmed guid, else its enclosure URL. An item with
  neither is skipped, and so is a later item with a key already seen.
"""

from __future__ import annotations

import re
from collections.abc import Iterator
from dataclasses import dataclass, field
from datetime import datetime
from typing import Any
from xml.etree.ElementTree import Element, ParseError, TreeBuilder

from defusedxml import DefusedXmlException
from defusedxml.ElementTree import DefusedXMLParser

from sonic_tools.feeds import values as v
from sonic_tools.ids import podcast_id
from sonic_tools.timeutil import format_timestamp

# Namespace URIs in their matching form (see _ns_key).
ITUNES = "www.itunes.com/dtds/podcast-1.0.dtd"
PODCAST = "podcastindex.org/namespace/1.0"
PODCAST_LEGACY = "github.com/podcastindex-org/podcast-namespace/blob/main/docs/1.0.md"
CONTENT = "purl.org/rss/1.0/modules/content"

_FEED_TYPES = frozenset({"episodic", "serial"})
_EPISODE_TYPES = frozenset({"full", "trailer", "bonus"})
_INTERNAL_SUBSET = re.compile(r"<!DOCTYPE[^>\[]*\[")


class FeedReadError(Exception):
    """The bytes are not a feed. ``kind`` is ``not-xml`` or ``not-rss``."""

    def __init__(self, kind: str, detail: str) -> None:
        super().__init__(f"{kind}: {detail}")
        self.kind = kind


@dataclass(frozen=True)
class Enclosure:
    url: str
    type: str | None
    length: int | None


@dataclass(frozen=True)
class Transcript:
    url: str
    type: str | None
    language: str | None
    rel: str | None


@dataclass(frozen=True)
class Person:
    name: str
    role: str  # lowercase; "host" when the feed does not say
    link: str | None
    image_url: str | None


@dataclass(frozen=True)
class Funding:
    url: str
    text: str | None


@dataclass(frozen=True)
class Recommendation:
    feed_url: str
    title: str | None


@dataclass(frozen=True)
class Item:
    key: str
    guid: str | None
    title: str | None
    published_at: datetime | None
    enclosure: Enclosure | None
    duration_sec: int | None
    season: int | None
    episode: int | None
    episode_type: str | None
    explicit: bool | None
    link: str | None
    image_url: str | None
    description: str | None
    chapters_url: str | None
    transcripts: tuple[Transcript, ...]
    people: tuple[Person, ...]
    funding: tuple[Funding, ...]


@dataclass(frozen=True)
class Skipped:
    index: int
    reason: str  # "no-key" or "duplicate-key"


@dataclass(frozen=True)
class Feed:
    id: str
    podcast_guid: str | None
    title: str | None
    author: str | None
    description: str | None
    link: str | None
    image_url: str | None
    language: str | None
    explicit: bool | None
    type: str | None
    new_feed_url: str | None
    people: tuple[Person, ...]
    funding: tuple[Funding, ...]
    podroll: tuple[Recommendation, ...]
    items: tuple[Item, ...]
    skipped: tuple[Skipped, ...]
    #: Raw values that did not parse, by field; for the live check's report.
    unparsed: dict[str, list[str]] = field(default_factory=dict, compare=False)


# --------------------------------------------------------------------------- XML access


def _ns_key(uri: str) -> str:
    """The form in which namespace URIs are compared."""
    uri = uri.lower()
    for scheme in ("http://", "https://"):
        if uri.startswith(scheme):
            uri = uri[len(scheme) :]
            break
    return uri.rstrip("/")


def _split(tag: str) -> tuple[str, str]:
    """``{uri}local`` into (matching form of the URI, local name)."""
    if tag.startswith("{"):
        uri, _, local = tag[1:].partition("}")
        return _ns_key(uri), local
    return "", tag


def _is(element: Element, namespaces: tuple[str, ...], local: str) -> bool:
    if not isinstance(element.tag, str):
        return False
    ns, name = _split(element.tag)
    return name == local and ns in namespaces


def _children(parent: Element, namespaces: tuple[str, ...], local: str) -> Iterator[Element]:
    return (child for child in parent if _is(child, namespaces, local))


def _child(parent: Element, namespaces: tuple[str, ...], local: str) -> Element | None:
    return next(_children(parent, namespaces, local), None)


def _text(element: Element | None) -> str | None:
    """All character data inside the element, or ``None`` if it is absent."""
    return None if element is None else "".join(element.itertext())


RSS = ("",)
ITUNES_NS = (ITUNES,)
PODCAST_NS = (PODCAST, PODCAST_LEGACY)
CONTENT_NS = (CONTENT,)


def _first_text(parent: Element, *sources: tuple[tuple[str, ...], str], clean=v.trim) -> str | None:
    """The first source whose cleaned text is not empty."""
    for namespaces, local in sources:
        value = clean(_text(_child(parent, namespaces, local)))
        if value is not None:
            return value
    return None


# --------------------------------------------------------------------------- parsing


_DECLARED_ENCODING = re.compile(
    rb"""^<\?xml\s[^>]*?encoding\s*=\s*["']([A-Za-z][A-Za-z0-9._:-]*)["']"""
)
# Characters XML 1.0 forbids anywhere: C0 controls other than tab, LF and CR, and U+FFFE/U+FFFF.
_FORBIDDEN = {
    code: None for code in [*range(0x00, 0x09), 0x0B, 0x0C, *range(0x0E, 0x20), 0xFFFE, 0xFFFF]
}


def decode_feed(data: bytes) -> str:
    """Bytes to text, the same way on every platform (fixtures/feeds/README.md, "Bytes").

    1. The encoding: a byte-order mark (UTF-8, UTF-16 LE or BE), else the XML
       declaration's ``encoding``, else UTF-8. The declaration is looked for
       after any leading XML whitespace.
    2. Strict decoding: malformed bytes, or an encoding the platform does not
       know, make the document ``not-xml``.
    3. Leading XML whitespace is dropped, line endings become LF, and the raw
       characters XML 1.0 forbids are removed.

    XML parsers disagree on all of these (Android's replaces bad bytes with
    U+FFFD; expat cannot read Shift_JIS), so the reader does them itself and
    hands the parser text whose encoding is no longer in question.
    """
    if data.startswith(b"\xef\xbb\xbf"):
        encoding, body = "utf-8", data[3:]
    elif data.startswith(b"\xff\xfe"):
        encoding, body = "utf-16-le", data[2:]
    elif data.startswith(b"\xfe\xff"):
        encoding, body = "utf-16-be", data[2:]
    else:
        declared = _DECLARED_ENCODING.match(data.lstrip(b" \t\r\n"))
        encoding, body = (declared.group(1).decode("ascii") if declared else "utf-8"), data
    try:
        text = body.decode(encoding)  # strict: malformed bytes raise
    except LookupError as error:
        raise FeedReadError("not-xml", f"unknown encoding {encoding!r}") from error
    except UnicodeDecodeError as error:
        raise FeedReadError("not-xml", f"not valid {encoding}: {error}") from error
    text = text.lstrip(v.XML_SPACE).replace("\r\n", "\n").replace("\r", "\n")
    return text.translate(_FORBIDDEN)


def _parse_xml(data: bytes) -> Element:
    text = decode_feed(data)
    if not text:
        raise FeedReadError("not-xml", "the document is empty")
    if _INTERNAL_SUBSET.search(text[:4096]):
        raise FeedReadError("not-xml", "a DOCTYPE with an internal subset is refused")
    # The text is handed over as UTF-8 with the parser's encoding fixed, so the
    # document's own declaration no longer matters.
    parser = DefusedXMLParser(target=TreeBuilder(), encoding="utf-8", forbid_dtd=False)
    try:
        parser.feed(text.encode("utf-8"))
        return parser.close()
    except (ParseError, DefusedXmlException, ValueError) as error:
        raise FeedReadError("not-xml", str(error)) from error


class _Unparsed:
    """Collects raw values that a field could not use."""

    def __init__(self) -> None:
        self.values: dict[str, list[str]] = {}

    def check(self, name: str, raw: str | None, parsed: object) -> None:
        if parsed is None and v.trim(raw) is not None:
            self.values.setdefault(name, []).append(raw.strip(v.XML_SPACE))


def _enclosure(item: Element) -> Enclosure | None:
    element = _child(item, RSS, "enclosure")
    if element is None:
        return None
    url = v.http_url(element.get("url"))
    if url is None:
        return None
    length = v.whole_number(element.get("length"), maximum=v.MAX_SAFE_INTEGER, zero=False)
    return Enclosure(url=url, type=v.trim(element.get("type")), length=length)


def _transcripts(item: Element) -> tuple[Transcript, ...]:
    found = []
    for element in _children(item, PODCAST_NS, "transcript"):
        url = v.http_url(element.get("url"))
        if url is not None:
            found.append(
                Transcript(
                    url=url,
                    type=v.trim(element.get("type")),
                    language=v.trim(element.get("language")),
                    rel=v.trim(element.get("rel")),
                )
            )
    return tuple(found)


def _people(parent: Element) -> tuple[Person, ...]:
    found = []
    for element in _children(parent, PODCAST_NS, "person"):
        name = v.title_text(_text(element))
        if name is not None:
            found.append(
                Person(
                    name=name,
                    role=v.ascii_lower(v.line(element.get("role")) or "host"),
                    link=v.http_url(element.get("href")),
                    image_url=v.http_url(element.get("img")),
                )
            )
    return tuple(dict.fromkeys(found))


def _funding(parent: Element) -> tuple[Funding, ...]:
    found = {}
    for element in _children(parent, PODCAST_NS, "funding"):
        url = v.http_url(element.get("url"))
        if url is not None:
            found.setdefault(url, Funding(url=url, text=v.title_text(_text(element))))
    return tuple(found.values())


def _podroll(channel: Element) -> tuple[Recommendation, ...]:
    podroll = _child(channel, PODCAST_NS, "podroll")
    found = {}
    for element in _children(podroll, PODCAST_NS, "remoteItem") if podroll is not None else ():
        url = v.http_url(element.get("feedUrl"))
        medium = v.ascii_lower(v.trim(element.get("medium")) or "podcast")
        if url is not None and medium == "podcast":
            title = v.title_text(element.get("title"))
            found.setdefault(url, Recommendation(feed_url=url, title=title))
    return tuple(found.values())


def _item(element: Element, key: str, unparsed: _Unparsed) -> Item:
    raw_date = _text(_child(element, RSS, "pubDate"))
    raw_duration = _text(_child(element, ITUNES_NS, "duration"))
    published = v.feed_date(raw_date)
    duration = v.duration_seconds(raw_duration)
    unparsed.check("pubDate", raw_date, published)
    unparsed.check("itunes:duration", raw_duration, duration)
    image = _child(element, ITUNES_NS, "image")
    chapters = _child(element, PODCAST_NS, "chapters")
    return Item(
        key=key,
        guid=v.trim(_text(_child(element, RSS, "guid"))),
        title=_first_text(element, (RSS, "title"), (ITUNES_NS, "title"), clean=v.title_text),
        published_at=published,
        enclosure=_enclosure(element),
        duration_sec=duration,
        season=v.whole_number(_text(_child(element, ITUNES_NS, "season"))),
        episode=v.whole_number(_text(_child(element, ITUNES_NS, "episode"))),
        episode_type=v.keyword(_text(_child(element, ITUNES_NS, "episodeType")), _EPISODE_TYPES),
        explicit=v.explicit_flag(_text(_child(element, ITUNES_NS, "explicit"))),
        link=v.http_url(_text(_child(element, RSS, "link"))),
        image_url=v.http_url(image.get("href")) if image is not None else None,
        description=_first_text(
            element, (CONTENT_NS, "encoded"), (RSS, "description"), (ITUNES_NS, "summary")
        ),
        chapters_url=v.http_url(chapters.get("url")) if chapters is not None else None,
        transcripts=_transcripts(element),
        people=_people(element),
        funding=_funding(element),
    )


def _item_key(element: Element) -> str | None:
    guid = v.trim(_text(_child(element, RSS, "guid")))
    if guid is not None:
        return guid
    enclosure = _child(element, RSS, "enclosure")
    return v.http_url(enclosure.get("url")) if enclosure is not None else None


def _channel_image(channel: Element) -> str | None:
    itunes_image = _child(channel, ITUNES_NS, "image")
    if itunes_image is not None and (url := v.http_url(itunes_image.get("href"))):
        return url
    image = _child(channel, RSS, "image")
    return v.http_url(_text(_child(image, RSS, "url"))) if image is not None else None


def read_feed(data: bytes, feed_url: str) -> Feed:
    """Read a feed. ``feed_url`` is the address the owner follows; it gives
    the show's id when the feed has no ``podcast:guid``."""
    root = _parse_xml(data)
    if not _is(root, RSS, "rss"):
        raise FeedReadError("not-rss", f"the root element is {root.tag!r}, not rss")
    channel = _child(root, RSS, "channel")
    if channel is None:
        raise FeedReadError("not-rss", "rss has no channel")

    unparsed = _Unparsed()
    items: list[Item] = []
    skipped: list[Skipped] = []
    seen: set[str] = set()
    for index, element in enumerate(_children(channel, RSS, "item")):
        key = _item_key(element)
        if key is None:
            skipped.append(Skipped(index, "no-key"))
        elif key in seen:
            skipped.append(Skipped(index, "duplicate-key"))
        else:
            seen.add(key)
            items.append(_item(element, key, unparsed))

    guid = v.trim(_text(_child(channel, PODCAST_NS, "guid")))
    return Feed(
        id=podcast_id(feed_url, guid),
        podcast_guid=guid,
        title=_first_text(channel, (RSS, "title"), clean=v.title_text),
        author=_first_text(channel, (ITUNES_NS, "author"), (RSS, "author"), clean=v.title_text),
        description=_first_text(channel, (RSS, "description"), (ITUNES_NS, "summary")),
        link=v.http_url(_text(_child(channel, RSS, "link"))),
        image_url=_channel_image(channel),
        language=v.line(_text(_child(channel, RSS, "language"))),
        explicit=v.explicit_flag(_text(_child(channel, ITUNES_NS, "explicit"))),
        type=v.keyword(_text(_child(channel, ITUNES_NS, "type")), _FEED_TYPES),
        new_feed_url=v.http_url(_text(_child(channel, ITUNES_NS, "new-feed-url"))),
        people=_people(channel),
        funding=_funding(channel),
        podroll=_podroll(channel),
        items=tuple(items),
        skipped=tuple(skipped),
        unparsed=unparsed.values,
    )


# --------------------------------------------------------------------------- JSON form


def _credits_json(source: Feed | Item) -> dict[str, Any]:
    return {
        "people": [
            {"name": p.name, "role": p.role, "link": p.link, "imageUrl": p.image_url}
            for p in source.people
        ],
        "funding": [{"url": f.url, "text": f.text} for f in source.funding],
    }


def _item_json(item: Item) -> dict[str, Any]:
    enclosure = item.enclosure
    return {
        "key": item.key,
        "guid": item.guid,
        "title": item.title,
        "publishedAt": format_timestamp(item.published_at) if item.published_at else None,
        "enclosure": None
        if enclosure is None
        else {"url": enclosure.url, "type": enclosure.type, "length": enclosure.length},
        "durationSec": item.duration_sec,
        "season": item.season,
        "episode": item.episode,
        "episodeType": item.episode_type,
        "explicit": item.explicit,
        "link": item.link,
        "imageUrl": item.image_url,
        "description": item.description,
        "chaptersUrl": item.chapters_url,
        "transcripts": [
            {"url": t.url, "type": t.type, "language": t.language, "rel": t.rel}
            for t in item.transcripts
        ],
        **_credits_json(item),
    }


def to_json(feed: Feed) -> dict[str, Any]:
    """The normalised form compared across platforms (every key always present)."""
    return {
        "feed": {
            "id": feed.id,
            "podcastGuid": feed.podcast_guid,
            "title": feed.title,
            "author": feed.author,
            "description": feed.description,
            "link": feed.link,
            "imageUrl": feed.image_url,
            "language": feed.language,
            "explicit": feed.explicit,
            "type": feed.type,
            "newFeedUrl": feed.new_feed_url,
            **_credits_json(feed),
            "podroll": [{"feedUrl": r.feed_url, "title": r.title} for r in feed.podroll],
        },
        "items": [_item_json(item) for item in feed.items],
        "skipped": [{"index": s.index, "reason": s.reason} for s in feed.skipped],
    }


def read_to_json(data: bytes, feed_url: str) -> dict[str, Any]:
    """Like ``to_json(read_feed(...))``, with a failure as ``{"error": kind}``."""
    try:
        return to_json(read_feed(data, feed_url))
    except FeedReadError as error:
        return {"error": error.kind}
