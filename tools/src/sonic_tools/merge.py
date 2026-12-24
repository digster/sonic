"""The reference merge: what a device does with its own data and Drive's.

Both apps implement these rules natively; the fixtures in
``schema/fixtures/merge`` hold them to it. See ``schema/README.md`` for the
rules in prose. In short:

Keyed files (subscriptions, saved, progress, playlists, bookmarks, digests)
    For each key, the candidates are the local and remote record and the local
    and remote removal marker, where present. The winner is the one with the
    latest time (``changedAt`` for a record, ``removedAt`` for a marker). On
    equal times a marker beats a record, and between two records or two
    markers the one whose canonical text sorts last wins, so every device picks
    the same one. Markers older than 90 days are then dropped.

First connect
    Nothing is removed: where a marker would win against a record, the newest
    record wins instead and its ``changedAt`` becomes *now*, so the other
    device sees a newer record and keeps it too.

History (add-only)
    The union of both sides' entries by id.

Top-level fields the contract does not know are taken from the remote file
(or from the local document when there is no remote file), so an older app
never strips what a newer one wrote.
"""

from __future__ import annotations

import logging
from dataclasses import dataclass
from datetime import datetime, timedelta
from enum import StrEnum
from typing import Any

from sonic_tools import canonical
from sonic_tools.kinds import SPECS, Kind, KindSpec, Record
from sonic_tools.timeutil import format_timestamp, parse_timestamp

log = logging.getLogger(__name__)

#: How long a removal marker is kept.
MARKER_LIFETIME = timedelta(days=90)

#: Fields that each writer sets for itself and that a merge leaves out.
HEADER_FIELDS = frozenset({"updatedAt", "generatedBy"})


class Mode(StrEnum):
    SYNC = "sync"
    FIRST_CONNECT = "first-connect"


class Guard(StrEnum):
    """A result the app must confirm with the owner before applying it."""

    #: The merge would leave no followed shows on a device that had some.
    CONFIRM_EMPTY_LIBRARY = "confirm-empty-library"


@dataclass(frozen=True)
class MergeResult:
    #: The merged file without ``updatedAt`` and ``generatedBy``; canonical.
    document: dict[str, Any]
    #: True when Drive's copy must be replaced (it is missing or differs).
    upload_needed: bool
    guard: Guard | None = None


@dataclass(frozen=True)
class _Candidate:
    """A record or a removal marker competing for one key."""

    item: Record
    time: datetime
    is_marker: bool
    text: str  # canonical text, the final tie-breaker

    def rank(self) -> tuple[datetime, bool, str]:
        # Later time wins; on a tie a marker (True) beats a record (False);
        # then the canonical text decides, identically on every device.
        return (self.time, self.is_marker, self.text)


def _body(kind: Kind, document: dict[str, Any] | None) -> dict[str, Any]:
    """A normalised copy of the document without the per-writer header fields."""
    if document is None:
        return {}
    normalised = canonical.normalise(kind, document)
    return {k: v for k, v in normalised.items() if k not in HEADER_FIELDS}


def _extras(spec: KindSpec, body: dict[str, Any]) -> dict[str, Any]:
    return {k: v for k, v in body.items() if k not in spec.known_top_level}


def _candidates(spec: KindSpec, body: dict[str, Any]) -> list[tuple[tuple[str, ...], _Candidate]]:
    found = []
    for record in body.get(spec.records, []):
        time = parse_timestamp(record[spec.time_field])
        found.append((spec.key(record), _Candidate(record, time, False, canonical.dumps(record))))
    for marker in body.get(spec.removed or "", []):
        time = parse_timestamp(marker["removedAt"])
        found.append((spec.key(marker), _Candidate(marker, time, True, canonical.dumps(marker))))
    return found


def _merge_keyed(
    spec: KindSpec, local: dict[str, Any], remote: dict[str, Any], now: datetime, mode: Mode
) -> tuple[list[Record], list[Record]]:
    by_key: dict[tuple[str, ...], list[_Candidate]] = {}
    for key, candidate in [*_candidates(spec, local), *_candidates(spec, remote)]:
        by_key.setdefault(key, []).append(candidate)

    records: list[Record] = []
    markers: list[Record] = []
    cutoff = now - MARKER_LIFETIME
    for key, candidates in by_key.items():
        winner = max(candidates, key=_Candidate.rank)
        if winner.is_marker and mode is Mode.FIRST_CONNECT:
            live = [c for c in candidates if not c.is_marker]
            if live:
                # Nothing is removed on first connect: keep the newest record
                # and restamp it so the other device keeps it as well.
                kept = dict(max(live, key=_Candidate.rank).item)
                kept[spec.time_field] = format_timestamp(now)
                log.info("first connect keeps %s despite a removal marker", list(key))
                records.append(kept)
                continue
        if winner.is_marker:
            if winner.time < cutoff:
                log.debug("dropping expired marker %s", list(key))
                continue
            markers.append(dict(winner.item))
        else:
            records.append(dict(winner.item))
    return records, markers


def _merge_history(local: dict[str, Any], remote: dict[str, Any]) -> list[Record]:
    by_id: dict[str, Record] = {}
    for entry in [*local.get("entries", []), *remote.get("entries", [])]:
        current = by_id.get(entry["id"])
        # Entries never change, so a clash means a bug somewhere; pick the
        # same survivor on every device rather than fail the sync.
        if current is None or canonical.dumps(entry) > canonical.dumps(current):
            by_id[entry["id"]] = entry
    return list(by_id.values())


def merge(
    kind: Kind,
    local: dict[str, Any] | None,
    remote: dict[str, Any] | None,
    *,
    now: datetime,
    mode: Mode = Mode.SYNC,
) -> MergeResult:
    """Merge a device's data (``local``) with Drive's file (``remote``).

    ``local`` is ``None`` when the device holds nothing of this kind; ``remote``
    is ``None`` when the file is missing on Drive. Both must be valid files of
    a supported version; validation happens before a merge, never inside it.
    """
    spec = SPECS[kind]
    local_body, remote_body = _body(kind, local), _body(kind, remote)

    merged: dict[str, Any] = {"schemaVersion": 1}
    merged.update(_extras(spec, remote_body if remote is not None else local_body))
    if spec.keyed:
        assert spec.removed is not None  # noqa: S101 - narrowing for the type checker
        records, markers = _merge_keyed(spec, local_body, remote_body, now, mode)
        merged[spec.records] = records
        merged[spec.removed] = markers
    else:
        years = {body["year"] for body in (local_body, remote_body) if "year" in body}
        if len(years) != 1:
            raise ValueError(f"history files disagree on the year or lack one: {sorted(years)}")
        merged["year"] = years.pop()
        merged[spec.records] = _merge_history(local_body, remote_body)

    merged = canonical.normalise(kind, merged)
    upload = remote is None or canonical.dumps(merged) != canonical.dumps(remote_body)

    guard = None
    if kind is Kind.SUBSCRIPTIONS and local_body.get("podcasts") and not merged["podcasts"]:
        guard = Guard.CONFIRM_EMPTY_LIBRARY

    log.info(
        "merged %s: %d records, upload=%s, guard=%s",
        kind,
        len(merged[spec.records]),
        upload,
        guard,
    )
    return MergeResult(merged, upload, guard)
