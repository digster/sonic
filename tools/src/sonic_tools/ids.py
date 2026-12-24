"""Show identity: the Podcasting 2.0 ``podcast:guid``.

A show's id is the ``<podcast:guid>`` from its feed. A feed without one gets
the id the Podcasting 2.0 spec would have assigned: a UUIDv5 in the podcast
namespace, seeded with the feed URL after the scheme and any trailing slashes
are removed. The id never changes after that, even if the feed moves.
"""

from __future__ import annotations

import hashlib
import re
import uuid

#: The "podcast" namespace from the podcast:guid specification.
PODCAST_NAMESPACE = uuid.UUID("ead4c236-bf58-58c6-a2c6-a6b28d128cb6")

_SCHEME = re.compile(r"^[A-Za-z][A-Za-z0-9+.-]*://")
_UUID = re.compile(r"^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$")


def guid_seed(feed_url: str) -> str:
    """The string the spec hashes: the URL without scheme or trailing slashes.

    Nothing else is changed: case, ``www.``, ports and query strings stay, as
    the spec says nothing about them.
    """
    return _SCHEME.sub("", feed_url.strip(), count=1).rstrip("/")


def podcast_guid_for_feed(feed_url: str) -> str:
    """The podcast:guid derived from a feed URL."""
    return str(uuid.uuid5(PODCAST_NAMESPACE, guid_seed(feed_url)))


def podcast_id(feed_url: str, feed_guid: str | None = None) -> str:
    """The id Sonic uses for a show.

    ``feed_guid`` is the text of the feed's ``<podcast:guid>``, if any. A value
    that is not a UUID is ignored, since the spec requires one.
    """
    if feed_guid is not None and _UUID.match(feed_guid.strip()):
        return feed_guid.strip().lower()
    return podcast_guid_for_feed(feed_url)


def transcript_file(show_id: str, episode_guid: str) -> str:
    """The name of the Drive file that holds one episode's transcript.

    A guid can be a URL of any length, so its digest stands in the name.
    """
    digest = hashlib.sha256(f"{show_id}\n{episode_guid}".encode()).hexdigest()
    return f"transcripts-{digest[:32]}.json"
