r"""Turning feed text into values: dates, durations, numbers, flags and URLs.

Every function takes the element's text (or ``None``) and returns a value or
``None``; none of them raises. The grammars are deliberately small and exact,
so the Kotlin and Swift parsers can implement the same ones. Anything outside
them is "unknown" (``None``), never a guess.

Every pattern is ASCII-only (``re.ASCII``): a digit is 0-9 and a space is XML
whitespace. Python's ``\d`` otherwise matches any Unicode digit (``١٢`` would
read as 12), Kotlin's matches only 0-9 and Swift's matches both, so the
contract has to say which.
"""

from __future__ import annotations

import re
from datetime import UTC, datetime, timedelta

from sonic_tools.timeutil import format_timestamp

#: XML's own whitespace. Other spaces (such as U+00A0) are ordinary characters.
XML_SPACE = " \t\r\n"
_XML_SPACE_RUN = re.compile(r"[ \t\r\n]+")

#: The largest value stored for an integer field (a signed 32-bit int).
MAX_INT32 = 2**31 - 1
MAX_SAFE_INTEGER = 2**53 - 1

_MONTHS = (
    "january",
    "february",
    "march",
    "april",
    "may",
    "june",
    "july",
    "august",
    "september",
    "october",
    "november",
    "december",
)

#: RFC 822 zone names (plus UTC), in minutes east of UTC. Any other letters
#: are read as UTC: the date stays right, the hour may be off.
_ZONES = {
    "UT": 0,
    "UTC": 0,
    "GMT": 0,
    "Z": 0,
    "EST": -300,
    "EDT": -240,
    "CST": -360,
    "CDT": -300,
    "MST": -420,
    "MDT": -360,
    "PST": -480,
    "PDT": -420,
}

# "Tue, 15 Dec 2026 12:00:00 +0000" and its common variants: the weekday is
# optional and never checked, the comma optional, the day one or two digits,
# the month a name or its prefix of three letters or more, the year four or
# two digits, the seconds optional, the zone a name or a numeric offset.
_RFC822 = re.compile(
    r"^(?:[A-Za-z]+\s*,?\s*)?"
    r"(?P<day>\d{1,2})\s+(?P<month>[A-Za-z]{3,})\.?\s+(?P<year>\d{4}|\d{2})\s+"
    r"(?P<hour>\d{1,2}):(?P<minute>\d{2})(?::(?P<second>\d{2}))?"
    r"(?:\s*(?P<zone>[A-Za-z]+|[+-]\d{2}:?\d{2}))?$",
    re.ASCII,
)

# ISO 8601 / RFC 3339, which some feeds use in pubDate: a date alone, or a
# date and time with an optional fraction and zone.
_ISO = re.compile(
    r"^(?P<year>\d{4})-(?P<month>\d{2})-(?P<day>\d{2})"
    r"(?:[Tt ](?P<hour>\d{2}):(?P<minute>\d{2})"
    r"(?::(?P<second>\d{2})(?:\.(?P<fraction>\d+))?)?"
    r"\s*(?P<zone>[Zz]|[+-]\d{2}:?\d{2})?)?$",
    re.ASCII,
)

_DURATION = re.compile(
    r"^(?:(?P<seconds>\d+)"
    r"|(?P<m_minutes>\d+):(?P<m_seconds>[0-5]?\d)"
    r"|(?P<h_hours>\d+):(?P<h_minutes>[0-5]?\d):(?P<h_seconds>[0-5]?\d))"
    r"(?:\.\d+)?$",
    re.ASCII,
)

_ENTITY = re.compile(r"&(?:#(\d+)|#[xX]([0-9A-Fa-f]+)|(amp|lt|gt|quot|apos));", re.ASCII)
_NAMED = {"amp": "&", "lt": "<", "gt": ">", "quot": '"', "apos": "'"}
_HTTP_URL = re.compile(r"^[Hh][Tt][Tt][Pp][Ss]?://[^ \t\r\n]+$")
_DIGITS = re.compile(r"^\d+$", re.ASCII)


def trim(text: str | None) -> str | None:
    """Strip XML whitespace from both ends; empty becomes ``None``."""
    if text is None:
        return None
    stripped = text.strip(XML_SPACE)
    return stripped or None


def line(text: str | None) -> str | None:
    """A one-line value: runs of XML whitespace become one space, ends trimmed."""
    if text is None:
        return None
    return trim(_XML_SPACE_RUN.sub(" ", text))


def decode_once(text: str) -> str:
    """Decode one more level of character references, as in a title.

    Publishers often escape twice, so ``&amp;amp;`` reaches the reader as
    ``&amp;``. One left-to-right pass replaces numeric references and the five
    XML entities; ``&amp;amp;`` becomes ``&amp;``, not ``&``. Other named
    entities (``&nbsp;``) and references to impossible characters stay as
    they are.
    """

    def replace(match: re.Match[str]) -> str:
        decimal, hexadecimal, name = match.groups()
        if name:
            return _NAMED[name]
        code = int(decimal) if decimal else int(hexadecimal, 16)
        if code == 0 or 0xD800 <= code <= 0xDFFF or code > 0x10FFFF:
            return match.group(0)
        return chr(code)

    return _ENTITY.sub(replace, text)


def ascii_lower(text: str) -> str:
    """ASCII capitals made small and nothing else changed, as every platform can do alike."""
    return "".join(chr(ord(c) + 32) if "A" <= c <= "Z" else c for c in text)


def title_text(text: str | None) -> str | None:
    """Titles and names: decode once more, then make one line."""
    return None if text is None else line(decode_once(text))


def http_url(text: str | None) -> str | None:
    """An absolute http(s) URL with no whitespace inside, or ``None``."""
    value = trim(text)
    return value if value and _HTTP_URL.match(value) else None


def keyword(text: str | None, allowed: frozenset[str]) -> str | None:
    """A lowercased keyword from a closed set (``serial``, ``trailer``…)."""
    value = trim(text)
    value = value.lower() if value else None
    return value if value in allowed else None


def explicit_flag(text: str | None) -> bool | None:
    value = (trim(text) or "").lower()
    if value in {"yes", "true", "explicit"}:
        return True
    if value in {"no", "false", "clean"}:
        return False
    return None


def whole_number(text: str | None, *, maximum: int = MAX_INT32, zero: bool = True) -> int | None:
    """Digits only (leading zeros allowed) and at most ``maximum``."""
    value = trim(text)
    if value is None or not _DIGITS.match(value):
        return None
    number = int(value)
    if number > maximum or (number == 0 and not zero):
        return None
    return number


def duration_seconds(text: str | None) -> int | None:
    """``itunes:duration`` in whole seconds: ``3600``, ``59:59``, ``1:02:03``.

    Minutes and hours may have any number of digits (``125:00`` is 125
    minutes); the parts after them must be below 60. A fraction is dropped.
    Zero means "unknown" and gives ``None``.
    """
    value = trim(text)
    match = _DURATION.match(value) if value else None
    if match is None:
        return None
    if match["seconds"] is not None:
        total = int(match["seconds"])
    elif match["m_minutes"] is not None:
        total = int(match["m_minutes"]) * 60 + int(match["m_seconds"])
    else:
        total = (
            int(match["h_hours"]) * 3600 + int(match["h_minutes"]) * 60 + int(match["h_seconds"])
        )
    return total if 0 < total <= MAX_INT32 else None


def _month_number(token: str) -> int | None:
    token = token.lower()
    for number, name in enumerate(_MONTHS, 1):
        if name.startswith(token):
            return number
    return None


def _offset_minutes(zone: str | None) -> int | None:
    """Minutes east of UTC for a zone token; ``None`` if it is malformed."""
    if zone is None:
        return 0
    if zone[0] in "+-":
        digits = zone[1:].replace(":", "")
        hours, minutes = int(digits[:2]), int(digits[2:])
        if hours > 23 or minutes > 59:
            return None
        sign = 1 if zone[0] == "+" else -1
        return sign * (hours * 60 + minutes)
    return _ZONES.get(zone.upper(), 0)


def _build(
    *, year: int, month: int, day: int, hour: int, minute: int, second: int, ms: int, offset: int
) -> datetime | None:
    """The UTC instant of a local date and time at ``offset`` minutes east of UTC."""
    try:
        local = datetime(year, month, day, hour, minute, second, ms * 1000, tzinfo=UTC)
        return local - timedelta(minutes=offset)
    except (ValueError, OverflowError):  # 30 February, hour 24, year 0 after the offset…
        return None


def _rfc822(match: re.Match[str]) -> datetime | None:
    month = _month_number(match["month"])
    offset = _offset_minutes(match["zone"])
    if month is None or offset is None:
        return None
    year = int(match["year"])
    if len(match["year"]) == 2:
        year += 2000 if year < 50 else 1900
    return _build(
        year=year,
        month=month,
        day=int(match["day"]),
        hour=int(match["hour"]),
        minute=int(match["minute"]),
        second=int(match["second"] or 0),
        ms=0,
        offset=offset,
    )


def _iso(match: re.Match[str]) -> datetime | None:
    zone = match["zone"]
    offset = _offset_minutes(None if zone is None or zone in "Zz" else zone)
    if offset is None:
        return None
    return _build(
        year=int(match["year"]),
        month=int(match["month"]),
        day=int(match["day"]),
        hour=int(match["hour"] or 0),
        minute=int(match["minute"] or 0),
        second=int(match["second"] or 0),
        ms=int((match["fraction"] or "")[:3].ljust(3, "0")),
        offset=offset,
    )


def feed_date(text: str | None) -> datetime | None:
    """A ``pubDate`` as an aware UTC datetime (milliseconds), or ``None``."""
    value = trim(text)
    if value is None:
        return None
    if match := _RFC822.match(value):
        return _rfc822(match)
    if match := _ISO.match(value):
        return _iso(match)
    return None


def feed_date_text(text: str | None) -> str | None:
    """The same date in the contract's canonical form, ``…T12:00:00.000Z``."""
    moment = feed_date(text)
    return format_timestamp(moment) if moment else None
