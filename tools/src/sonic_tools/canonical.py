"""The canonical writer: one exact byte sequence for any given data.

Two devices holding the same records must write the same bytes, so the writer
pins down every choice a JSON library would otherwise make. The rules, also
written out in ``schema/README.md``:

* UTF-8 without a byte-order mark, ``\\n`` line endings, a final newline.
* Two-space indentation, one member or element per line, ``": "`` after keys;
  empty arrays and objects as ``[]`` and ``{}``.
* Object keys sorted by Unicode code point.
* Strings escaped as in RFC 8785: only ``"``, ``\\`` and U+0000-U+001F;
  ``\\b \\f \\n \\r \\t`` in short form, the rest as lowercase ``\\u00xx``.
  Everything else, ``/`` and non-ASCII included, is written as is.
* Numbers as in RFC 8785 (ECMAScript ``Number.prototype.toString``): integral
  values without a fraction (``2``, not ``2.0``), others in the shortest form
  that reads back to the same double.
* Record arrays sorted as ``kinds.KindSpec.sort_key`` says; playlist items keep
  their order; arrays inside unknown fields keep theirs.
* Known timestamp fields rewritten in canonical form (UTC, ms, ``Z``).
"""

from __future__ import annotations

import contextlib
import copy
import json
import math
from collections.abc import Callable
from decimal import Decimal
from typing import Any

from sonic_tools.kinds import SPECS, Kind
from sonic_tools.timeutil import canonical_timestamp

_SHORT_ESCAPES = {
    '"': '\\"',
    "\\": "\\\\",
    "\b": "\\b",
    "\f": "\\f",
    "\n": "\\n",
    "\r": "\\r",
    "\t": "\\t",
}

#: Up to this size every integer is a double exactly (RFC 7493, I-JSON).
MAX_SAFE_INTEGER = 2**53 - 1


def is_exact_double(value: int) -> bool:
    """True when an IEEE 754 double holds this integer without rounding."""
    try:
        return int(float(value)) == value
    except OverflowError:
        return False


# ECMAScript switches to exponent notation outside 1e-7 < |x| < 1e21.
_MAX_PLAIN_EXPONENT = 21
_MIN_PLAIN_EXPONENT = -6


class DuplicateKeyError(ValueError):
    """A JSON object names the same member twice."""


def _has_lone_surrogate(text: str) -> bool:
    return any(0xD800 <= ord(char) <= 0xDFFF for char in text)


def _reject_duplicates(pairs: list[tuple[str, Any]]) -> dict[str, Any]:
    result: dict[str, Any] = {}
    for key, value in pairs:
        if key in result:
            raise DuplicateKeyError(f"duplicate object key {key!r}")
        if _has_lone_surrogate(key):
            raise ValueError("an object key holds a lone surrogate")
        result[key] = value
    return result


def _reject_constant(name: str) -> Any:
    raise ValueError(f"{name} is not valid JSON")


def _finite_float(literal: str) -> float:
    value = float(literal)
    if not math.isfinite(value):  # 1E400 would otherwise read as infinity
        raise ValueError(f"number {literal} is out of range for a double")
    return value


def _check_strings(value: Any) -> None:
    """Refuse strings with lone surrogates (``"\\ud800"``): they cannot be UTF-8."""
    if isinstance(value, str):
        if _has_lone_surrogate(value):
            raise ValueError("a string holds a lone surrogate")
    elif isinstance(value, list):
        for item in value:
            _check_strings(item)
    elif isinstance(value, dict):
        for item in value.values():
            _check_strings(item)


def loads(data: bytes | str) -> Any:
    """Parse JSON strictly.

    Refused: a byte-order mark, invalid UTF-8, duplicate keys, ``NaN`` and
    ``Infinity``, numbers too large for a double, and lone surrogates.
    Platform JSON libraries disagree on these (which duplicate wins, whether
    ``1E400`` is infinity), so the contract rejects them outright.
    """
    if isinstance(data, bytes):
        if data.startswith(b"\xef\xbb\xbf"):
            raise ValueError("file starts with a byte-order mark")
        data = data.decode("utf-8")
    value = json.loads(
        data,
        object_pairs_hook=_reject_duplicates,
        parse_constant=_reject_constant,
        parse_float=_finite_float,
    )
    _check_strings(value)
    return value


def format_number(value: int | float) -> str:
    """Serialise a number as RFC 8785 / ECMAScript does."""
    if isinstance(value, bool):  # bool is an int subclass; never a number here
        raise TypeError("booleans are not numbers")
    if isinstance(value, int):
        if abs(value) <= MAX_SAFE_INTEGER:
            return str(value)  # identical to the ECMAScript form
        # Like RFC 8785, the contract treats every number as an IEEE 754
        # double, which is how Kotlin and Swift read them. A larger integer is
        # allowed only if a double holds it exactly, and is then written as
        # ECMAScript writes that double (1e21, not 1000000000000000000000).
        if not is_exact_double(value):
            raise ValueError(f"integer {value} is not exactly representable as a double")
        value = float(value)
    if not math.isfinite(value):
        raise ValueError("NaN and infinities cannot be written as JSON")
    if value == 0:
        return "0"  # covers -0.0 as well
    # repr() gives the shortest digit string that round-trips (Python >= 3.1);
    # Decimal splits it into digits and exponent without changing them.
    _, digit_tuple, exponent = Decimal(repr(abs(value))).as_tuple()
    if not isinstance(exponent, int):  # only NaN/Infinity have a str exponent
        raise ValueError(f"unexpected number {value!r}")
    raw = "".join(map(str, digit_tuple))
    digits = raw.rstrip("0") or "0"
    exponent += len(raw) - len(digits)  # trailing zeros move into the exponent
    k = len(digits)  # number of significant digits
    n = exponent + k  # position of the decimal point relative to the digits
    if k <= n <= _MAX_PLAIN_EXPONENT:
        text = digits + "0" * (n - k)
    elif 0 < n <= _MAX_PLAIN_EXPONENT:
        text = f"{digits[:n]}.{digits[n:]}"
    elif _MIN_PLAIN_EXPONENT < n <= 0:
        text = "0." + "0" * (-n) + digits
    else:
        e = n - 1
        mantissa = digits[0] + (f".{digits[1:]}" if k > 1 else "")
        text = f"{mantissa}e{'+' if e >= 0 else '-'}{abs(e)}"
    return f"-{text}" if value < 0 else text


def quote(text: str) -> str:
    """Quote a string as RFC 8785 does."""
    out = ['"']
    for char in text:
        escaped = _SHORT_ESCAPES.get(char)
        if escaped is not None:
            out.append(escaped)
        elif ord(char) < 0x20:
            out.append(f"\\u{ord(char):04x}")
        elif 0xD800 <= ord(char) <= 0xDFFF:
            raise ValueError("lone surrogate in string; it cannot be written as UTF-8")
        else:
            out.append(char)
    out.append('"')
    return "".join(out)


def _dump(value: Any, indent: str, out: list[str]) -> None:
    if value is None:
        out.append("null")
    elif value is True:
        out.append("true")
    elif value is False:
        out.append("false")
    elif isinstance(value, int | float):
        out.append(format_number(value))
    elif isinstance(value, str):
        out.append(quote(value))
    elif isinstance(value, list):
        if not value:
            out.append("[]")
            return
        inner = indent + "  "
        out.append("[\n")
        for index, item in enumerate(value):
            out.append(inner)
            _dump(item, inner, out)
            out.append(",\n" if index < len(value) - 1 else "\n")
        out.append(indent + "]")
    elif isinstance(value, dict):
        if not value:
            out.append("{}")
            return
        inner = indent + "  "
        out.append("{\n")
        keys = sorted(value)  # code point order
        for index, key in enumerate(keys):
            out.append(f"{inner}{quote(key)}: ")
            _dump(value[key], inner, out)
            out.append(",\n" if index < len(keys) - 1 else "\n")
        out.append(indent + "}")
    else:
        raise TypeError(f"cannot write {type(value).__name__} as JSON")


def dumps(value: Any) -> str:
    """Serialise any JSON value in canonical text form, with a final newline."""
    out: list[str] = []
    _dump(value, "", out)
    out.append("\n")
    return "".join(out)


def _normalise_timestamps(record: Any, fields: frozenset[str]) -> None:
    """Rewrite the named timestamp fields of a dict in canonical form, in place.

    Values that are not timestamps are left as they are for the validator to
    report; anything that is not a dict is ignored for the same reason.
    """
    if not isinstance(record, dict):
        return
    for name in fields:
        value = record.get(name)
        if isinstance(value, str):
            with contextlib.suppress(ValueError):
                record[name] = canonical_timestamp(value)


def _sort_in_place(items: list[Any], key: Callable[[Any], tuple[str, ...]]) -> None:
    """Sort records; a malformed array is left in order for the validator to report."""
    if all(isinstance(item, dict) for item in items):
        with contextlib.suppress(KeyError, TypeError):
            items.sort(key=key)


def normalise(kind: Kind, document: dict[str, Any]) -> dict[str, Any]:
    """Return a copy with canonical timestamps and records in canonical order.

    Only fields the contract knows are touched; unknown fields are kept as
    they are (apart from key order and number form, which the text writer
    fixes everywhere).
    """
    spec = SPECS[kind]
    doc = copy.deepcopy(document)
    _normalise_timestamps(doc, frozenset({"updatedAt"}))

    records = doc.get(spec.records)
    if isinstance(records, list):
        for record in records:
            _normalise_timestamps(record, spec.record_timestamps)
            items = record.get("items") if isinstance(record, dict) else None
            if kind is Kind.PLAYLISTS and isinstance(items, list):
                for item in items:  # playlist items keep their play order
                    _normalise_timestamps(item, frozenset({"publishedAt"}))
        _sort_in_place(records, spec.sort_key)

    removed = doc.get(spec.removed) if spec.removed else None
    if isinstance(removed, list):
        for marker in removed:
            _normalise_timestamps(marker, frozenset({"removedAt"}))
        _sort_in_place(removed, spec.key)
    return doc


def write(kind: Kind, document: dict[str, Any]) -> str:
    """The canonical text of a Drive file."""
    return dumps(normalise(kind, document))
