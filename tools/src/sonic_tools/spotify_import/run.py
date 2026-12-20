"""The import in one go: Spotify library in, matched feeds and episodes out.

1. Read the followed shows and the saved episodes.
2. Find each followed show's feed in the directory, and the feed of every
   show a saved episode comes from (a saved episode's show need not be
   followed). The best close match is taken.
3. Fetch each of those feeds once and match the saved episodes to its items.

This is the plain, non-interactive path; the TUI drives the same
``ImportSession`` step by step and lets the owner change any choice. Network
access goes through the objects passed in, so tests run it offline.
"""

from __future__ import annotations

from collections.abc import Callable

from sonic_tools.spotify_import.feeds import Feed
from sonic_tools.spotify_import.output import ImportResult
from sonic_tools.spotify_import.session import Directory, ImportSession, Library, Options

__all__ = ["Options", "run_import"]


def run_import(
    spotify: Library,
    directory: Directory,
    fetch_feed: Callable[[str], Feed],
    options: Options | None = None,
    progress: Callable[[str], None] = lambda _message: None,
) -> ImportResult:
    session = ImportSession(spotify, directory, fetch_feed, options)
    session.load_library()
    session.run_all(progress)
    return session.result()
