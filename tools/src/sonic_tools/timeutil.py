"""Timestamps in the Drive files.

Reading is tolerant: any RFC 3339 date-time with ``Z`` or a numeric offset and
any number of fractional digits. Writing is strict: UTC, ``Z``, exactly three
fractional digits (``2026-12-18T18:03:00.000Z``). Times are compared at
millisecond precision, so finer digits are dropped when a value is read.
"""

from __future__ import annotations

import re
from datetime import UTC, datetime, timedelta

_RFC3339 = re.compile(
    r"^(?P<date>\d{4}-\d{2}-\d{2})T(?P<time>\d{2}:\d{2}:\d{2})"
    r"(?:\.(?P<frac>\d+))?(?P<tz>Z|[+-]\d{2}:\d{2})\Z",  # \Z: no trailing newline
    re.ASCII,  # digits are 0-9 only, as in the JSON Schema pattern
)


def parse_timestamp(value: str) -> datetime:
    """Parse an RFC 3339 timestamp into an aware UTC datetime, truncated to ms.

    Raises ``ValueError`` for anything that is not a well-formed RFC 3339
    date-time, including impossible dates such as February 30.
    """
    match = _RFC3339.match(value)
    if match is None:
        raise ValueError(f"not an RFC 3339 timestamp: {value!r}")
    # Keep only milliseconds: the contract compares times at that precision.
    frac = (match["frac"] or "")[:3].ljust(3, "0")
    tz = "+00:00" if match["tz"] == "Z" else match["tz"]
    try:
        parsed = datetime.fromisoformat(f"{match['date']}T{match['time']}.{frac}{tz}")
        return parsed.astimezone(UTC)
    except OverflowError as error:  # e.g. year 1 at +01:00 is before year 1 in UTC
        raise ValueError(f"timestamp out of range: {value!r}") from error


def format_timestamp(moment: datetime) -> str:
    """Format an aware datetime in the canonical form: UTC, ms, ``Z``."""
    if moment.tzinfo is None:
        raise ValueError("naive datetimes are ambiguous; pass an aware datetime")
    utc = moment.astimezone(UTC)
    return utc.strftime("%Y-%m-%dT%H:%M:%S.") + f"{utc.microsecond // 1000:03d}Z"


def canonical_timestamp(value: str) -> str:
    """Rewrite a timestamp string in canonical form (raises ``ValueError``)."""
    return format_timestamp(parse_timestamp(value))


def utc_now() -> datetime:
    """The current time, truncated to milliseconds like every stored time."""
    now = datetime.now(UTC)
    return now - timedelta(microseconds=now.microsecond % 1000)
