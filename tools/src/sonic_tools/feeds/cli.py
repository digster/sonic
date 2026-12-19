"""``sonic-tools feeds``: read one feed, or run the live check on real feeds."""

from __future__ import annotations

import argparse
import logging
import sys
from collections.abc import Callable
from datetime import datetime
from pathlib import Path

import httpx

from sonic_tools import __version__, canonical
from sonic_tools.feeds.live import http_fetcher, load_list, run_live_check
from sonic_tools.feeds.reader import read_to_json
from sonic_tools.paths import repo_root

log = logging.getLogger(__name__)

USER_AGENT = f"sonic-tools/{__version__}"


def _read(args: argparse.Namespace) -> int:
    """Print the normalised form of a feed file, as the corpus stores it."""
    feed_url = args.feed_url or f"https://feeds.example.com/{args.path.name}"
    result = read_to_json(args.path.read_bytes(), feed_url)
    sys.stdout.write(canonical.dumps(result))
    return 1 if "error" in result else 0


def _live(args: argparse.Namespace) -> int:
    corpus = repo_root() / "fixtures" / "feeds"
    feeds = load_list(args.list or corpus / "live-feeds.json")
    if args.only:
        feeds = [f for f in feeds if args.only.casefold() in f.name.casefold()]
    out: Path = args.out or corpus / "live"
    with httpx.Client(timeout=60.0, headers={"User-Agent": USER_AGENT}) as client:
        results = run_live_check(
            feeds,
            out,
            http_fetcher(client),
            now=datetime.now().astimezone(),
            progress=lambda message: log.info("%s", message),
        )
    crashed = [r for r in results if r.status == "crashed"]
    read = sum(r.status == "ok" for r in results)
    print(f"Read {read} of {len(results)} feeds; report: {out / 'report.md'}")
    if crashed:
        print(f"The reader crashed on {len(crashed)} feed(s): a bug to fix.", file=sys.stderr)
    return 1 if crashed else 0


def register(
    sub: argparse._SubParsersAction, commands: dict[str, Callable[[argparse.Namespace], int]]
) -> None:
    feeds = sub.add_parser("feeds", help="the reference feed reader and the live feed check")
    actions = feeds.add_subparsers(dest="feeds_command", required=True)

    p = actions.add_parser("read", help="print a feed file in normalised form")
    p.add_argument("path", type=Path)
    p.add_argument("--feed-url", help="the address the feed is followed at (gives the show id)")
    p.set_defaults(handler=_read)

    p = actions.add_parser(
        "live", help="download real feeds into a git-ignored folder and check them"
    )
    p.add_argument("--list", type=Path, help="feed list (default: fixtures/feeds/live-feeds.json)")
    p.add_argument("--out", type=Path, help="output folder (default: fixtures/feeds/live)")
    p.add_argument("--only", help="only feeds whose name contains this text")
    p.set_defaults(handler=_live)

    commands["feeds"] = lambda args: args.handler(args)
