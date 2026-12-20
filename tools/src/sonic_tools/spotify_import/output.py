"""The files an import leaves behind for the apps and for the owner.

* ``subscriptions.opml``: the matched followed shows; either app imports it.
* ``spotify-playlist.json``: the matched saved episodes as one new playlist,
  in the ``playlists.json`` format of ``schema/``; either app imports it.
* ``report.md``: what was matched, and everything that was not.
"""

from __future__ import annotations

import re
import uuid
from dataclasses import dataclass, field
from datetime import date, datetime
from email.utils import format_datetime
from pathlib import Path
from typing import Any
from xml.etree.ElementTree import Element, SubElement, indent, tostring

from sonic_tools import GENERATED_BY, canonical
from sonic_tools.ids import podcast_id
from sonic_tools.kinds import Kind
from sonic_tools.spotify_import.feeds import Feed, FeedItem
from sonic_tools.spotify_import.matching import FeedSource, ShowMatch
from sonic_tools.spotify_import.spotify import SpotifyEpisode, SpotifyShow
from sonic_tools.timeutil import format_timestamp
from sonic_tools.validate import Outcome, validate_bytes

#: Same rule as ``httpUrl`` in schema/common.schema.json.
_HTTP_URL = re.compile(r"^[Hh][Tt][Tt][Pp][Ss]?://[^ \t\r\n]+\Z")

OPML_FILE = "subscriptions.opml"
PLAYLIST_FILE = "spotify-playlist.json"
REPORT_FILE = "report.md"


@dataclass(frozen=True)
class MatchedEpisode:
    episode: SpotifyEpisode
    feed: Feed
    item: FeedItem


@dataclass(frozen=True)
class UnmatchedEpisode:
    episode: SpotifyEpisode
    reason: str


@dataclass
class ImportResult:
    shows: list[ShowMatch] = field(default_factory=list)
    unmatched_shows: list[SpotifyShow] = field(default_factory=list)
    episodes: list[MatchedEpisode] = field(default_factory=list)
    unmatched_episodes: list[UnmatchedEpisode] = field(default_factory=list)
    #: Followed shows the owner left out of the OPML while reviewing.
    excluded_shows: list[SpotifyShow] = field(default_factory=list)
    #: Matched saved episodes the owner left out of the playlist.
    excluded_episodes: list[SpotifyEpisode] = field(default_factory=list)


def playlist_name(day: date) -> str:
    """``Spotify, 19 Dec 2026``: the source and the day of the import."""
    return f"Spotify, {day.day} {day:%b %Y}"


def build_opml(shows: list[ShowMatch], now: datetime) -> bytes:
    opml = Element("opml", version="2.0")
    head = SubElement(opml, "head")
    SubElement(head, "title").text = "Shows followed on Spotify"
    SubElement(head, "dateCreated").text = format_datetime(now)
    body = SubElement(opml, "body")
    for match in sorted(shows, key=lambda m: m.result.title.casefold()):
        SubElement(
            body,
            "outline",
            type="rss",
            text=match.result.title,
            title=match.result.title,
            xmlUrl=match.result.feed_url,
        )
    indent(opml)
    return tostring(opml, encoding="utf-8", xml_declaration=True) + b"\n"


def _item(match: MatchedEpisode) -> dict[str, Any]:
    item: dict[str, Any] = {
        "podcastId": podcast_id(match.feed.url, match.feed.podcast_guid),
        "episodeGuid": match.item.guid,
        "title": match.item.title or match.episode.name,
        "podcastTitle": match.feed.title or match.episode.show.name,
        "feedUrl": match.feed.url,
    }
    # Cached details are optional: one the contract would reject is left out.
    if match.item.enclosure_url and _HTTP_URL.match(match.item.enclosure_url):
        item["enclosureUrl"] = match.item.enclosure_url
    if match.item.published:
        item["publishedAt"] = format_timestamp(match.item.published)
    if match.item.duration_sec is not None:
        item["durationSec"] = match.item.duration_sec
    return item


def build_playlist(episodes: list[MatchedEpisode], now: datetime, name: str | None = None) -> str:
    """A playlists.json-format file holding one new playlist, in canonical form.

    The playlist gets a fresh random id, so importing again adds another
    playlist instead of replacing the earlier one. Spotify's order (most
    recently saved first) is kept, and an episode saved twice appears once.
    [name] defaults to "Spotify, <day>".
    """
    items: list[dict[str, Any]] = []
    seen: set[tuple[str, str]] = set()
    for match in episodes:
        item = _item(match)
        key = (item["podcastId"], item["episodeGuid"])
        if key not in seen:
            seen.add(key)
            items.append(item)
    stamp = format_timestamp(now)
    document = {
        "schemaVersion": 1,
        "updatedAt": stamp,
        "generatedBy": GENERATED_BY,
        "playlists": [
            {
                "id": str(uuid.uuid4()),
                "name": name or playlist_name(now.date()),
                "source": "spotify",
                "createdAt": stamp,
                "changedAt": stamp,
                "items": items,
            }
        ],
        "removed": [],
    }
    text = canonical.write(Kind.PLAYLISTS, document)
    # Never hand the apps a file the contract rejects.
    result = validate_bytes(Kind.PLAYLISTS, text.encode("utf-8"), check_canonical=True)
    if result.outcome is not Outcome.VALID or not result.canonical:
        raise ValueError(f"the playlist file breaks the contract: {result.errors}")
    return text


def _md(text: str) -> str:
    """Escape the characters that would break a Markdown table cell."""
    return text.replace("\\", "\\\\").replace("|", "\\|").replace("\n", " ")


def _how(match: ShowMatch) -> str:
    """The report's Score column: the score, and how the feed was chosen if not automatically."""
    if match.source is FeedSource.PASTED:
        return "pasted"
    if match.source is FeedSource.PICKED:
        return f"{match.score:.2f}, picked"
    return f"{match.score:.2f}"


def build_report(result: ImportResult, now: datetime) -> str:
    lines = [
        "# Spotify import",
        "",
        f"Run at {format_timestamp(now)}.",
        "",
        f"- Followed shows matched to a feed: {len(result.shows)}",
        f"- Followed shows not matched: {len(result.unmatched_shows)}",
        f"- Saved episodes matched: {len(result.episodes)}",
        f"- Saved episodes not matched: {len(result.unmatched_episodes)}",
        *(
            [f"- Followed shows you left out: {len(result.excluded_shows)}"]
            if result.excluded_shows
            else []
        ),
        *(
            [f"- Saved episodes you left out: {len(result.excluded_episodes)}"]
            if result.excluded_episodes
            else []
        ),
        "",
        f"Import `{OPML_FILE}` for the shows and `{PLAYLIST_FILE}` for the saved episodes.",
        "Check the matches below before importing; a show matched to the wrong feed is easy",
        "to unfollow, but only if you notice it.",
    ]
    if result.shows:
        lines += ["", "## Matched shows", "", "| Spotify | Feed | Score |", "| --- | --- | --- |"]
        for m in sorted(result.shows, key=lambda m: m.show.name.casefold()):
            lines.append(f"| {_md(m.show.name)} | {_md(m.result.feed_url)} | {_how(m)} |")
    if result.unmatched_shows:
        lines += [
            "",
            "## Shows not matched",
            "",
            "No public feed was found. These may be Spotify-only shows, or listed under a",
            "different name: search for them in Sonic, or paste their RSS link.",
            "",
        ]
        for show in sorted(result.unmatched_shows, key=lambda s: s.name.casefold()):
            lines.append(f"- {_md(show.name)}" + (f" ({show.url})" if show.url else ""))
    if result.excluded_shows:
        lines += ["", "## Shows you left out", ""]
        for show in sorted(result.excluded_shows, key=lambda s: s.name.casefold()):
            lines.append(f"- {_md(show.name)}")
    if result.excluded_episodes:
        lines += ["", "## Saved episodes you left out", ""]
        for episode in result.excluded_episodes:
            lines.append(f"- {_md(episode.show.name)}: {_md(episode.name)}")
    if result.unmatched_episodes:
        lines += ["", "## Saved episodes not matched", "", "| Show | Episode | Released | Why |"]
        lines.append("| --- | --- | --- | --- |")
        for miss in result.unmatched_episodes:
            released = miss.episode.release_date.isoformat() if miss.episode.release_date else "?"
            lines.append(
                f"| {_md(miss.episode.show.name)} | {_md(miss.episode.name)} | {released} "
                f"| {_md(miss.reason)} |"
            )
    return "\n".join(lines) + "\n"


def write_outputs(
    result: ImportResult, out_dir: Path, now: datetime, playlist: str | None = None
) -> list[Path]:
    """Write the three files; refuses to overwrite an earlier import.

    [playlist] names the playlist of saved episodes ("Spotify, <day>" by default).
    """
    out_dir.mkdir(parents=True, exist_ok=True)
    targets = {
        OPML_FILE: build_opml(result.shows, now),
        PLAYLIST_FILE: build_playlist(result.episodes, now, playlist).encode("utf-8"),
        REPORT_FILE: build_report(result, now).encode("utf-8"),
    }
    existing = [name for name in targets if (out_dir / name).exists()]
    if existing:
        raise FileExistsError(f"{out_dir} already holds {', '.join(existing)}; choose --out")
    written = []
    for name, data in targets.items():
        (out_dir / name).write_bytes(data)
        written.append(out_dir / name)
    return written
