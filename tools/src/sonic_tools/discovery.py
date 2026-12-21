"""Finding shows: reading the directory's answers, pasted links and Spotify pages.

The reference for ``fixtures/directory/README.md``. Each function turns its
input into the JSON-shaped value the fixtures hold, so the apps (SonicDirectory
on the Mac) can be held to the same cases byte for byte.

Three readers:

* :func:`read_directory`: an iTunes Search API answer (search or lookup) into
  ``{"shows": [...]}``, or an error.
* :func:`classify`: whatever was typed or pasted into the search field into
  words, a feed address, or a link to a show on Apple Podcasts or Spotify.
* :func:`read_spotify_page`: a Spotify show or episode page into the show's
  name (and publisher), since Spotify shares no feed addresses.
"""

from __future__ import annotations

import re
from typing import Any

from sonic_tools import canonical

# --------------------------------------------------------------------------- text

#: Unicode's White_Space property, exactly. ``str.strip`` and ``str.split``
#: use ``str.isspace``, which also counts U+001C to U+001F; Swift and Kotlin
#: follow the property, so the rules spell the set out.
WHITE_SPACE = frozenset(
    "\t\n\x0b\x0c\r \x85\xa0\u1680"
    + "".join(chr(code) for code in range(0x2000, 0x200B))
    + "\u2028\u2029\u202f\u205f\u3000"
)
_WHITE_SPACE_RUN = re.compile("[" + re.escape("".join(sorted(WHITE_SPACE))) + "]+")

#: The largest integer every platform reads exactly from JSON (2^53 - 1).
MAX_ID = 2**53 - 1

#: Lower case for ASCII capitals only: ``str.lower`` also folds the Kelvin sign
#: and others into ASCII letters, which the apps' rules do not.
ASCII_LOWER = str.maketrans("ABCDEFGHIJKLMNOPQRSTUVWXYZ", "abcdefghijklmnopqrstuvwxyz")


def ascii_lower(text: str) -> str:
    """``text`` with ASCII capitals made small and nothing else changed."""
    return text.translate(ASCII_LOWER)


def trim(text: str) -> str:
    """``text`` without leading and trailing White_Space characters."""
    start, end = 0, len(text)
    while start < end and text[start] in WHITE_SPACE:
        start += 1
    while end > start and text[end - 1] in WHITE_SPACE:
        end -= 1
    return text[start:end]


def collapse(text: str) -> str:
    """``text`` trimmed, with each run of White_Space made one space."""
    return _WHITE_SPACE_RUN.sub(" ", trim(text))


def _has_web_scheme(text: str) -> bool:
    """Starts with ``http://`` or ``https://`` (ASCII letters in any case) and has more."""
    lower = ascii_lower(text[:8])
    for scheme in ("http://", "https://"):
        if lower.startswith(scheme) and len(text) > len(scheme):
            return True
    return False


# --------------------------------------------------------------------------- the directory


def _text(raw: dict[str, Any], key: str) -> str | None:
    """A string field, trimmed; missing, empty or of another type gives None."""
    value = raw.get(key)
    if not isinstance(value, str):
        return None
    return trim(value) or None


def _whole(value: Any, low: int) -> int | None:
    """An integer literal from ``low`` to 2^53 - 1, or None.

    The strict reader gives ``int`` only for literals without a fraction or an
    exponent (``12.0`` and ``1.5E2`` are floats); ``bool`` is an ``int`` in
    Python and must be refused by name.
    """
    if isinstance(value, bool) or not isinstance(value, int):
        return None
    return value if low <= value <= MAX_ID else None


def _show(raw: Any) -> dict[str, Any] | None:
    """One directory result as the contract's show, or None when it is left out."""
    if not isinstance(raw, dict) or raw.get("kind") != "podcast":
        return None
    show_id = _whole(raw.get("collectionId"), 1)
    feed_url = _text(raw, "feedUrl")
    if show_id is None or feed_url is None or not _has_web_scheme(feed_url):
        return None
    artwork = next(
        (
            url
            for key in ("artworkUrl600", "artworkUrl100", "artworkUrl60", "artworkUrl30")
            if (url := _text(raw, key)) is not None and _has_web_scheme(url)
        ),
        None,
    )
    return {
        "id": show_id,
        "feedUrl": feed_url,
        "title": _text(raw, "collectionName") or _text(raw, "trackName"),
        "author": _text(raw, "artistName"),
        "artworkUrl": artwork,
        "episodeCount": _whole(raw.get("trackCount"), 0),
        "genre": _text(raw, "primaryGenreName"),
    }


def read_directory(data: bytes) -> dict[str, Any]:
    """An iTunes Search API answer as ``{"shows": [...]}`` or ``{"error": ...}``.

    Results keep the directory's order. One without a usable id or web feed is
    left out, and so is one repeating the id or feed of a show already kept.
    """
    try:
        value = canonical.loads(data)
    except ValueError:  # includes invalid UTF-8 and the strict reader's refusals
        return {"error": "not-json"}
    if not isinstance(value, dict):
        return {"error": "not-directory"}
    results = value.get("results", [])
    if not isinstance(results, list):
        return {"error": "not-directory"}
    shows: list[dict[str, Any]] = []
    seen_ids: set[int] = set()
    seen_feeds: set[str] = set()
    for raw in results:
        show = _show(raw)
        if show is None or show["id"] in seen_ids or show["feedUrl"] in seen_feeds:
            continue
        seen_ids.add(show["id"])
        seen_feeds.add(show["feedUrl"])
        shows.append(show)
    return {"shows": shows}


# --------------------------------------------------------------------------- pasted text

_APP_SCHEMES = ("feed://", "itpc://", "pcast://", "podcast://")
_APPLE_HOSTS = frozenset({"podcasts.apple.com", "itunes.apple.com"})
_SPOTIFY_HOSTS = frozenset(
    {"open.spotify.com", "play.spotify.com", "spotify.link", "spotify.app.link"}
)
_SPOTIFY_ID = re.compile(r"[0-9A-Za-z]{22}")
_APPLE_ID = re.compile(r"id([0-9]+)")


def normalise_feed_address(text: str) -> str | None:
    """A typed or pasted feed address as both apps follow it, or None.

    The rules of ``FeedAddress.normalise`` (Mac) and ``normaliseFeedUrl``
    (Android): podcast-app schemes read as https, ``feed:https://`` loses its
    prefix, https is added when no scheme is given, and only http(s) remain.
    """
    url = trim(text)
    if not url or any(char in WHITE_SPACE for char in url):
        return None
    lower = ascii_lower(url)
    for scheme in _APP_SCHEMES:
        if lower.startswith(scheme):
            url = "https://" + url[len(scheme) :]
            break
    if ascii_lower(url).startswith("feed:"):
        url = url[5:]
    if "://" not in url:
        return "https://" + url
    scheme = ascii_lower(url.split("://", 1)[0])
    return url if scheme in ("http", "https") else None


def _host_and_path(url: str) -> tuple[str, list[str]]:
    """The lower-case host (no user, port or ``www.``) and the path's non-empty segments."""
    rest = url.split("://", 1)[1]
    end = min((i for i in (rest.find(c) for c in "/?#") if i >= 0), default=len(rest))
    authority, after = rest[:end], rest[end:]
    host = ascii_lower(authority.rsplit("@", 1)[-1].split(":", 1)[0])
    host = host.removeprefix("www.")
    path_end = min((i for i in (after.find(c) for c in "?#") if i >= 0), default=len(after))
    return host, [segment for segment in after[:path_end].split("/") if segment]


def _apple(segments: list[str]) -> dict[str, Any]:
    if "podcast" in segments:
        for segment in segments[segments.index("podcast") + 1 :]:
            if (match := _APPLE_ID.fullmatch(segment)) is not None:
                show_id = int(match.group(1))
                if 1 <= show_id <= MAX_ID:
                    return {"kind": "apple", "id": show_id}
                break
    return {"kind": "unsupported", "service": "apple"}


def _spotify(kind: str, show_or_episode_id: str) -> dict[str, Any]:
    if kind in ("show", "episode") and _SPOTIFY_ID.fullmatch(show_or_episode_id):
        return {"kind": f"spotify-{kind}", "id": show_or_episode_id}
    return {"kind": "unsupported", "service": "spotify"}


def _spotify_path(segments: list[str]) -> dict[str, Any]:
    index = 0
    while index < len(segments) and (
        segments[index] == "embed" or segments[index].startswith("intl-")
    ):
        index += 1
    if index + 1 < len(segments):
        return _spotify(segments[index], segments[index + 1])
    return {"kind": "unsupported", "service": "spotify"}


def _spotify_uri(text: str) -> dict[str, Any]:
    """``spotify:show:<id>`` or ``spotify:episode:<id>``; anything else is unsupported."""
    parts = text.split(":")
    if len(parts) == 3:
        return _spotify(parts[1], parts[2])
    return {"kind": "unsupported", "service": "spotify"}


def _is_address(text: str) -> bool:
    """Whether trimmed text is meant as a web address rather than words."""
    return (
        "://" in text
        or ascii_lower(text[:5]) == "feed:"
        or (not any(char in WHITE_SPACE for char in text) and "." in text and "/" in text)
    )


def _address(text: str) -> dict[str, Any]:
    """A web address: a show on Apple Podcasts or Spotify, or a feed to follow."""
    url = normalise_feed_address(text)
    if url is None:
        return {"kind": "unsupported", "service": None}
    host, segments = _host_and_path(url)
    if host in _APPLE_HOSTS:
        return _apple(segments)
    if host in _SPOTIFY_HOSTS:
        return _spotify_path(segments)
    return {"kind": "feed", "url": url}


def classify(text: str) -> dict[str, Any]:
    """What the search field was given; see ``fixtures/directory/README.md``."""
    trimmed = trim(text)
    if not trimmed:
        return {"kind": "empty"}
    if ascii_lower(trimmed[:8]) == "spotify:":
        return _spotify_uri(trimmed)
    if _is_address(trimmed):
        return _address(trimmed)
    return {"kind": "terms", "text": collapse(trimmed)}


# --------------------------------------------------------------------------- Spotify pages

_HTML_SPACE = " \t\n\x0c\r"
_META_START = re.compile(r"<meta(?=[ \t\n\x0c\r/>])", re.IGNORECASE)
_NAMED = {"amp": "&", "lt": "<", "gt": ">", "quot": '"', "apos": "'", "nbsp": "\xa0"}
_REFERENCE = re.compile(r"&(#[0-9]+|#[xX][0-9A-Fa-f]+|[A-Za-z]+);")


def _attributes(html: str, start: int) -> dict[str, str]:
    """The attributes of the tag whose name ends at ``start``; names in lower case.

    A name repeated in one tag keeps its first value, as browsers do.
    """
    attributes: dict[str, str] = {}
    i, n = start, len(html)
    while i < n:
        char = html[i]
        if char in _HTML_SPACE or char == "/":
            i += 1
            continue
        if char == ">":
            break
        name_start = i
        while i < n and html[i] not in _HTML_SPACE and html[i] not in "/>=":
            i += 1
        name = ascii_lower(html[name_start:i])
        j = i
        while j < n and html[j] in _HTML_SPACE:
            j += 1
        value = ""
        if j < n and html[j] == "=":
            j += 1
            while j < n and html[j] in _HTML_SPACE:
                j += 1
            if j < n and html[j] in "\"'":
                quote = html[j]
                close = html.find(quote, j + 1)
                close = n if close < 0 else close
                value, i = html[j + 1 : close], close + 1
            else:
                value_start = j
                while j < n and html[j] not in _HTML_SPACE and html[j] != ">":
                    j += 1
                value, i = html[value_start:j], j
        attributes.setdefault(name, value)
    return attributes


def _decode(match: re.Match[str]) -> str:
    name = match.group(1)
    if name.startswith("#"):
        digits = name[1:]
        code = int(digits[1:], 16) if digits[:1] in "xX" else int(digits)
        if code == 0 or 0xD800 <= code <= 0xDFFF or code > 0x10FFFF:
            return "\ufffd"
        return chr(code)
    return _NAMED.get(name, match.group(0))


def _meta_content(html: str) -> dict[str, str]:
    """The first ``content`` for each key (``property``, else ``name``)."""
    found: dict[str, str] = {}
    for match in _META_START.finditer(html):
        attributes = _attributes(html, match.end())
        key = attributes.get("property", attributes.get("name"))
        if key is not None and "content" in attributes:
            found.setdefault(key, collapse(_REFERENCE.sub(_decode, attributes["content"])))
    return found


def read_spotify_page(html: str, link: str) -> dict[str, Any]:
    """The show a Spotify page names: ``{"title", "publisher"}`` or ``{"error": "no-show"}``.

    ``link`` is the kind of link the page was fetched for: ``spotify-show`` or
    ``spotify-episode``.
    """
    meta = _meta_content(html)
    parts = [trim(part) for part in meta.get("og:description", "").split("\u00b7")]
    title: str | None
    publisher: str | None = None
    if link == "spotify-episode":
        title = " \u00b7 ".join(parts[:-1]) if len(parts) >= 2 else None
    else:
        title = meta.get("og:title")
        if len(parts) >= 2 and parts[0] == "Podcast":
            publisher = parts[1] or None
    if not title:
        return {"error": "no-show"}
    return {"title": title, "publisher": publisher}
