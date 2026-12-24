"""What each Drive file looks like: its collections, record keys and sort order.

Every rule that differs between the eight files is described here once, so the
canonical writer, the validator and the merge can stay generic.
"""

from __future__ import annotations

import re
from collections.abc import Callable
from dataclasses import dataclass
from enum import StrEnum
from typing import Any

Record = dict[str, Any]
Key = tuple[str, ...]


class Kind(StrEnum):
    """The eight kinds of file in the Sonic Drive folder."""

    SUBSCRIPTIONS = "subscriptions"
    SAVED = "saved"
    PROGRESS = "progress"
    PLAYLISTS = "playlists"
    BOOKMARKS = "bookmarks"
    DIGESTS = "digests"
    TRANSCRIPTS = "transcripts"
    HISTORY = "history"


def _id_key(record: Record) -> Key:
    return (record["id"],)


def _episode_key(record: Record) -> Key:
    return (record["podcastId"], record["episodeGuid"])


@dataclass(frozen=True)
class KindSpec:
    """How one kind of file is laid out."""

    kind: Kind
    schema_file: str
    #: Name of the array holding the records, e.g. ``podcasts``.
    records: str
    #: Name of the array holding removal markers; ``None`` for the add-only history.
    removed: str | None
    #: Identity of a record (and of its removal marker).
    key: Callable[[Record], Key]
    #: Field holding the time a record last changed. Newest wins on merge.
    #: For history this is the start time, used only for ordering.
    time_field: str
    #: Fields in a record (and in nested playlist items) that hold timestamps,
    #: rewritten to canonical form by the writer.
    record_timestamps: frozenset[str]
    #: Fields at the top level besides the header and the collections.
    extra_known_top_level: frozenset[str] = frozenset()

    @property
    def keyed(self) -> bool:
        """Keyed files merge record by record with newest-wins and removal markers."""
        return self.removed is not None

    def sort_key(self, record: Record) -> tuple[str, ...]:
        """Canonical order of the records array.

        Strings compare by Unicode code point (Python's default). Timestamps
        are already canonical when this runs, and canonical timestamps are
        fixed-width UTC strings, so string order is time order.
        """
        if self.kind is Kind.HISTORY:
            return (record["startedAt"], record["id"])
        return self.key(record)

    @property
    def known_top_level(self) -> frozenset[str]:
        names = {"schemaVersion", "updatedAt", "generatedBy", self.records}
        if self.removed:
            names.add(self.removed)
        return frozenset(names) | self.extra_known_top_level


SPECS: dict[Kind, KindSpec] = {
    Kind.SUBSCRIPTIONS: KindSpec(
        kind=Kind.SUBSCRIPTIONS,
        schema_file="subscriptions.schema.json",
        records="podcasts",
        removed="removed",
        key=_id_key,
        time_field="changedAt",
        record_timestamps=frozenset({"changedAt", "subscribedAt"}),
    ),
    Kind.SAVED: KindSpec(
        kind=Kind.SAVED,
        schema_file="saved.schema.json",
        records="episodes",
        removed="removed",
        key=_episode_key,
        time_field="changedAt",
        record_timestamps=frozenset({"changedAt", "savedAt", "publishedAt"}),
    ),
    Kind.PROGRESS: KindSpec(
        kind=Kind.PROGRESS,
        schema_file="progress.schema.json",
        records="episodes",
        removed="removed",
        key=_episode_key,
        time_field="changedAt",
        record_timestamps=frozenset({"changedAt"}),
    ),
    Kind.PLAYLISTS: KindSpec(
        kind=Kind.PLAYLISTS,
        schema_file="playlists.schema.json",
        records="playlists",
        removed="removed",
        key=_id_key,
        time_field="changedAt",
        record_timestamps=frozenset({"changedAt", "createdAt", "publishedAt"}),
    ),
    Kind.BOOKMARKS: KindSpec(
        kind=Kind.BOOKMARKS,
        schema_file="bookmarks.schema.json",
        records="bookmarks",
        removed="removed",
        key=_id_key,
        time_field="changedAt",
        record_timestamps=frozenset({"changedAt", "createdAt", "publishedAt"}),
    ),
    Kind.DIGESTS: KindSpec(
        kind=Kind.DIGESTS,
        schema_file="digests.schema.json",
        records="digests",
        removed="removed",
        key=_episode_key,
        time_field="changedAt",
        record_timestamps=frozenset({"changedAt"}),
    ),
    # One file for each episode, fetched when it is opened: not part of a sync's merges.
    Kind.TRANSCRIPTS: KindSpec(
        kind=Kind.TRANSCRIPTS,
        schema_file="transcripts.schema.json",
        records="episodes",
        removed="removed",
        key=_episode_key,
        time_field="changedAt",
        record_timestamps=frozenset({"changedAt"}),
    ),
    Kind.HISTORY: KindSpec(
        kind=Kind.HISTORY,
        schema_file="history.schema.json",
        records="entries",
        removed=None,
        key=_id_key,
        time_field="startedAt",
        record_timestamps=frozenset({"startedAt"}),
        extra_known_top_level=frozenset({"year"}),
    ),
}

_FILE_NAME = re.compile(
    r"^(subscriptions|saved|progress|playlists|bookmarks|digests|transcripts|history)(?:[-.]|$)"
)


def kind_from_filename(name: str) -> Kind | None:
    """Guess a file's kind from its name: ``history-2026.json`` is history.

    Fixture files follow the same rule (``subscriptions-minimal.json``).
    """
    match = _FILE_NAME.match(name)
    return Kind(match.group(1)) if match else None


def history_year_from_filename(name: str) -> int | None:
    """The year in ``history-<year>.json``, or ``None`` for other names."""
    match = re.match(r"^history-(\d{4})\.json$", name)
    return int(match.group(1)) if match else None
