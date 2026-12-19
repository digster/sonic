"""``sonic-tools spotify-import``: bring the Spotify library over to Sonic.

Setup, once: create an app at developer.spotify.com, add the redirect URI
``http://127.0.0.1:8888/callback`` (or the port given with ``--port``), and put
its client id in ``SONIC_SPOTIFY_CLIENT_ID`` or pass ``--client-id``.
"""

from __future__ import annotations

import argparse
import logging
import os
import sys
from collections.abc import Callable
from datetime import datetime
from pathlib import Path

import httpx

from sonic_tools import __version__
from sonic_tools.spotify_import.auth import AuthError, sign_in
from sonic_tools.spotify_import.directory import ItunesDirectory
from sonic_tools.spotify_import.feeds import fetch_feed
from sonic_tools.spotify_import.output import write_outputs
from sonic_tools.spotify_import.run import Options, run_import
from sonic_tools.spotify_import.spotify import SpotifyClient, SpotifyError

log = logging.getLogger(__name__)

CLIENT_ID_ENV = "SONIC_SPOTIFY_CLIENT_ID"
TOKEN_ENV = "SONIC_SPOTIFY_ACCESS_TOKEN"  # noqa: S105 - the variable's name, not a token

#: A generic client name: the tool sends nothing about its user.
USER_AGENT = f"sonic-tools/{__version__}"


def _run(args: argparse.Namespace) -> int:
    now = datetime.now().astimezone()
    out_dir: Path = args.out or Path(f"spotify-import-{now:%Y-%m-%d}")
    with httpx.Client(timeout=30.0, headers={"User-Agent": USER_AGENT}) as http:
        token = args.access_token or os.environ.get(TOKEN_ENV)
        if not token:
            client_id = args.client_id or os.environ.get(CLIENT_ID_ENV)
            if not client_id:
                print(f"Set {CLIENT_ID_ENV} or pass --client-id (see --help).", file=sys.stderr)
                return 2
            try:
                token = sign_in(http, client_id, port=args.port, open_browser=not args.no_browser)
            except AuthError as error:
                log.error("%s", error)
                return 1
        try:
            result = run_import(
                SpotifyClient(http, token),
                ItunesDirectory(http, country=args.country, min_interval=args.search_interval),
                lambda url: fetch_feed(http, url),
                Options(shows=not args.skip_shows, episodes=not args.skip_episodes),
                progress=lambda message: log.info("%s", message),
            )
        except SpotifyError as error:
            log.error("%s", error)
            return 1
    written = write_outputs(result, out_dir, now)
    print(
        f"Matched {len(result.shows)} of {len(result.shows) + len(result.unmatched_shows)} "
        f"followed shows and {len(result.episodes)} of "
        f"{len(result.episodes) + len(result.unmatched_episodes)} saved episodes."
    )
    for path in written:
        print(f"  {path}")
    return 0


def register(
    sub: argparse._SubParsersAction, commands: dict[str, Callable[[argparse.Namespace], int]]
) -> None:
    """Add the subcommand to the parser."""
    p = sub.add_parser(
        "spotify-import",
        help="import followed shows (as OPML) and saved episodes (as a playlist) from Spotify",
        description=__doc__,
        formatter_class=argparse.RawDescriptionHelpFormatter,
    )
    p.add_argument("--client-id", help=f"Spotify app client id (default: ${CLIENT_ID_ENV})")
    p.add_argument("--port", type=int, default=8888, help="loopback port for the sign-in reply")
    p.add_argument("--no-browser", action="store_true", help="print the sign-in link only")
    p.add_argument(
        "--access-token", help=f"use this token instead of signing in (default: ${TOKEN_ENV})"
    )
    p.add_argument("--out", type=Path, help="output folder (default: spotify-import-<date>)")
    p.add_argument("--country", default="US", help="iTunes store country to search")
    p.add_argument(
        "--search-interval", type=float, default=3.0, help="seconds between directory searches"
    )
    p.add_argument("--skip-shows", action="store_true", help="do not import followed shows")
    p.add_argument("--skip-episodes", action="store_true", help="do not import saved episodes")
    commands["spotify-import"] = _run
