"""The live check: real feeds, read on demand and never committed.

The committed corpus is synthetic. This check downloads the feeds listed in
``fixtures/feeds/live-feeds.json`` into a git-ignored folder, writes the
reference reader's output beside each one in the corpus's manifest format,
and reports what the reader could not use. Each app's parser tests also read
that folder when it exists, so both apps can be checked against real feeds
without any publisher's text entering the repository.
"""

from __future__ import annotations

import json
import logging
import re
import traceback
from collections import Counter
from collections.abc import Callable
from dataclasses import dataclass, field
from datetime import datetime
from pathlib import Path

import httpx

from sonic_tools import __version__, canonical
from sonic_tools.feeds.reader import Feed, FeedReadError, read_feed, to_json

log = logging.getLogger(__name__)

#: Downloads larger than this are abandoned (the largest surveyed feed was 15 MB).
MAX_BYTES = 64 * 1024 * 1024
#: How many raw values to show per field in the report.
SAMPLES = 3


@dataclass(frozen=True)
class LiveFeed:
    name: str
    feed_url: str


@dataclass
class LiveResult:
    feed: LiveFeed
    status: str  # ok, fetch-failed, not-xml, not-rss, crashed
    detail: str = ""
    file: str | None = None
    items: int = 0
    skipped: Counter[str] = field(default_factory=Counter)
    #: Items lacking each value, among the items read.
    missing: Counter[str] = field(default_factory=Counter)
    unparsed: dict[str, list[str]] = field(default_factory=dict)


def load_list(path: Path) -> list[LiveFeed]:
    raw = json.loads(path.read_text(encoding="utf-8"))
    return [LiveFeed(entry["name"], entry["feedUrl"]) for entry in raw["feeds"]]


def slug(index: int, name: str) -> str:
    """A file name for a feed: its position and an ASCII version of its name."""
    words = re.sub(r"[^a-z0-9]+", "-", name.lower()).strip("-")[:40].rstrip("-")
    return f"{index:02d}-{words or 'feed'}"


def http_fetcher(client: httpx.Client) -> Callable[[str], bytes]:
    """Download a feed, following redirects, refusing anything over MAX_BYTES."""

    def fetch(url: str) -> bytes:
        with client.stream("GET", url, follow_redirects=True) as response:
            response.raise_for_status()
            chunks, size = [], 0
            for chunk in response.iter_bytes():
                size += len(chunk)
                if size > MAX_BYTES:
                    raise ValueError(f"larger than {MAX_BYTES // (1024 * 1024)} MB")
                chunks.append(chunk)
            return b"".join(chunks)

    return fetch


def _summarise(result: LiveResult, feed: Feed) -> None:
    result.items = len(feed.items)
    result.skipped = Counter(s.reason for s in feed.skipped)
    for item in feed.items:
        for name, value in (
            ("title", item.title),
            ("publishedAt", item.published_at),
            ("enclosure", item.enclosure),
            ("durationSec", item.duration_sec),
        ):
            if value is None:
                result.missing[name] += 1
    result.unparsed = {
        name: list(dict.fromkeys(values))[:SAMPLES] for name, values in feed.unparsed.items()
    }


def check_feed(index: int, entry: LiveFeed, fetch: Callable[[str], bytes], out: Path) -> LiveResult:
    """Fetch, store and read one feed. Never raises: problems become a status."""
    name = slug(index, entry.name)
    try:
        data = fetch(entry.feed_url)
    except (httpx.HTTPError, ValueError) as error:
        log.warning("%s: fetch failed: %s", entry.name, error)
        return LiveResult(entry, "fetch-failed", str(error))
    (out / f"{name}.xml").write_bytes(data)
    result = LiveResult(entry, "ok", file=name)
    try:
        feed = read_feed(data, entry.feed_url)
    except FeedReadError as error:
        result.status, result.detail = error.kind, str(error)
        document = {"error": error.kind}
    except Exception:  # a crash is a reader bug: reported, never raised
        result.status, result.detail = "crashed", traceback.format_exc(limit=3)
        log.error("%s: the reader crashed\n%s", entry.name, result.detail)
        return result
    else:
        _summarise(result, feed)
        document = to_json(feed)
    (out / f"{name}.json").write_text(canonical.dumps(document), encoding="utf-8", newline="\n")
    return result


def _manifest(results: list[LiveResult], when: datetime) -> dict:
    return {
        "description": f"Live copies of real feeds, fetched {when:%Y-%m-%d %H:%M %Z} by "
        f"sonic-tools {__version__}. Not committed. Same format as cases/manifest.json.",
        "cases": [
            {
                "name": r.file,
                "feed": f"{r.file}.xml",
                "expected": f"{r.file}.json",
                "feedUrl": r.feed.feed_url,
                "covers": f"Live copy of {r.feed.name}",
            }
            for r in results
            if r.file and r.status != "crashed"
        ],
    }


def _md(text: str) -> str:
    return text.replace("|", "\\|").replace("\n", " ")


def build_report(results: list[LiveResult], when: datetime) -> str:
    items = sum(r.items for r in results)
    statuses = Counter(r.status for r in results)
    lines = [
        "# Live feed check",
        "",
        f"{len(results)} feeds, fetched {when:%Y-%m-%d %H:%M %Z}: "
        + ", ".join(f"{n} {s}" for s, n in sorted(statuses.items()))
        + f". {items} items read.",
        "",
        "| Feed | Status | Items | Skipped | No date | No duration | No enclosure | No title |",
        "| --- | --- | --- | --- | --- | --- | --- | --- |",
    ]
    for r in results:
        skipped = ", ".join(f"{n} {reason}" for reason, n in sorted(r.skipped.items())) or "0"
        m = r.missing
        lines.append(
            f"| {_md(r.feed.name)} | {r.status} | {r.items} | {skipped} | {m['publishedAt']} "
            f"| {m['durationSec']} | {m['enclosure']} | {m['title']} |"
        )
    unparsed = [r for r in results if r.unparsed]
    lines += ["", "## Values the reader could not use", ""]
    if not unparsed:
        lines.append("None: every date and duration present was read.")
    for r in unparsed:
        for name, samples in sorted(r.unparsed.items()):
            shown = "; ".join(f"`{_md(s[:60])}`" for s in samples)
            lines.append(f"- {_md(r.feed.name)}, {name}: {shown}")
    problems = [r for r in results if r.status not in {"ok"}]
    if problems:
        lines += ["", "## Feeds that were not read", ""]
        lines += [f"- {_md(r.feed.name)} ({r.status}): {_md(r.detail[:200])}" for r in problems]
    return "\n".join(lines) + "\n"


def run_live_check(
    feeds: list[LiveFeed],
    out: Path,
    fetch: Callable[[str], bytes],
    *,
    now: datetime,
    progress: Callable[[str], None] = lambda _message: None,
) -> list[LiveResult]:
    """Check every feed; write the files, manifest.json and report.md to ``out``."""
    out.mkdir(parents=True, exist_ok=True)
    results = []
    for index, entry in enumerate(feeds):
        progress(f"{index + 1}/{len(feeds)} {entry.name}")
        results.append(check_feed(index, entry, fetch, out))
    (out / "manifest.json").write_text(
        canonical.dumps(_manifest(results, now)), encoding="utf-8", newline="\n"
    )
    (out / "report.md").write_text(build_report(results, now), encoding="utf-8")
    return results
