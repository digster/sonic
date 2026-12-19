"""Validation of Drive files, in the order every reader applies it.

1. Syntax: UTF-8 JSON, no byte-order mark, no duplicate keys.
2. Envelope: an object with an integer ``schemaVersion``. A version above the
   supported one makes the file *newer*: not applied and never overwritten.
3. Schema: the file's own JSON Schema in ``schema/``.
4. Rules a JSON Schema cannot express: unique keys, a key either live or
   removed but not both, no episode twice in a playlist, history entries in
   the file's year.

An optional fifth check compares the bytes with the canonical writer's output.
"""

from __future__ import annotations

import json
import logging
from collections import Counter
from dataclasses import dataclass, field
from enum import StrEnum
from functools import cache
from pathlib import Path
from typing import Any

from jsonschema import Draft202012Validator
from referencing import Registry, Resource

from sonic_tools import canonical
from sonic_tools.kinds import SPECS, Kind
from sonic_tools.paths import schema_dir
from sonic_tools.timeutil import parse_timestamp

log = logging.getLogger(__name__)

#: The highest schemaVersion this code understands.
SUPPORTED_SCHEMA_VERSION = 1


class Outcome(StrEnum):
    VALID = "valid"
    INVALID = "invalid"
    NEWER = "newer"


class Layer(StrEnum):
    """Which check rejected a file; fixtures name it so apps can match."""

    SYNTAX = "syntax"
    SCHEMA = "schema"
    RULES = "rules"


@dataclass
class Result:
    outcome: Outcome
    layer: Layer | None = None
    errors: list[str] = field(default_factory=list)
    #: ``None`` when not checked; otherwise whether the bytes are canonical.
    canonical: bool | None = None
    document: dict[str, Any] | None = None

    @property
    def ok(self) -> bool:
        return self.outcome is Outcome.VALID and self.canonical is not False


@cache
def _registry(directory: Path) -> Registry:
    resources = []
    for path in sorted(directory.glob("*.schema.json")):
        contents = json.loads(path.read_text(encoding="utf-8"))
        resources.append((contents["$id"], Resource.from_contents(contents)))
    return Registry().with_resources(resources)


@cache
def _validator(directory: Path, schema_file: str) -> Draft202012Validator:
    contents = json.loads((directory / schema_file).read_text(encoding="utf-8"))
    Draft202012Validator.check_schema(contents)
    return Draft202012Validator(contents, registry=_registry(directory))


def _schema_errors(directory: Path, schema_file: str, document: Any) -> list[str]:
    validator = _validator(directory, schema_file)
    errors = sorted(validator.iter_errors(document), key=lambda e: list(e.absolute_path))
    return [f"{'/'.join(map(str, e.absolute_path)) or '(root)'}: {e.message}" for e in errors]


def _duplicates(keys: list[tuple[str, ...]]) -> list[tuple[str, ...]]:
    return [key for key, count in Counter(keys).items() if count > 1]


def _inexact_integers(value: Any, path: str = "") -> list[str]:
    """Paths of integers no double holds exactly, anywhere in the document.

    Python reads such integers exactly while Kotlin and Swift round them, so
    two devices would disagree about the data.
    """
    if isinstance(value, bool):
        return []
    if isinstance(value, int):
        return [] if canonical.is_exact_double(value) else [path or "(root)"]
    if isinstance(value, dict):
        return [p for k, v in value.items() for p in _inexact_integers(v, f"{path}/{k}")]
    if isinstance(value, list):
        return [p for i, v in enumerate(value) for p in _inexact_integers(v, f"{path}/{i}")]
    return []


def rule_errors(kind: Kind, document: dict[str, Any], *, file_year: int | None = None) -> list[str]:
    """Check the rules that the JSON Schemas cannot express.

    Assumes the document already passed its schema.
    """
    spec = SPECS[kind]
    errors = [
        f"{p}: integer not exactly representable as a double" for p in _inexact_integers(document)
    ]
    record_keys = [spec.key(r) for r in document[spec.records]]
    for key in _duplicates(record_keys):
        errors.append(f"{spec.records}: key {list(key)} appears more than once")

    if spec.removed:
        marker_keys = [spec.key(m) for m in document[spec.removed]]
        for key in _duplicates(marker_keys):
            errors.append(f"{spec.removed}: key {list(key)} appears more than once")
        for key in sorted(set(record_keys) & set(marker_keys)):
            errors.append(f"key {list(key)} is both in {spec.records} and in {spec.removed}")

    if kind is Kind.PLAYLISTS:
        for playlist in document["playlists"]:
            item_keys = [(i["podcastId"], i["episodeGuid"]) for i in playlist["items"]]
            for key in _duplicates(item_keys):
                errors.append(f"playlist {playlist['id']}: episode {list(key)} appears twice")

    if kind is Kind.HISTORY:
        year = document["year"]
        if file_year is not None and file_year != year:
            errors.append(f"year is {year} but the file name says {file_year}")
        for entry in document["entries"]:
            started = parse_timestamp(entry["startedAt"])
            if started.year != year:
                errors.append(f"entry {entry['id']} started in {started.year}, not {year}")
    return errors


def validate_document(
    kind: Kind, document: Any, *, file_year: int | None = None, directory: Path | None = None
) -> Result:
    """Run checks 2 to 4 on parsed JSON."""
    directory = directory or schema_dir()
    envelope = _schema_errors(directory, "envelope.schema.json", document)
    if envelope:
        return Result(Outcome.INVALID, Layer.SCHEMA, envelope)
    if document["schemaVersion"] > SUPPORTED_SCHEMA_VERSION:
        return Result(
            Outcome.NEWER,
            errors=[f"schemaVersion {document['schemaVersion']} is newer than this reader"],
        )
    errors = _schema_errors(directory, SPECS[kind].schema_file, document)
    if errors:
        return Result(Outcome.INVALID, Layer.SCHEMA, errors)
    errors = rule_errors(kind, document, file_year=file_year)
    if errors:
        return Result(Outcome.INVALID, Layer.RULES, errors)
    return Result(Outcome.VALID, document=document)


def validate_bytes(
    kind: Kind,
    data: bytes,
    *,
    file_year: int | None = None,
    check_canonical: bool = False,
    directory: Path | None = None,
) -> Result:
    """Run every check on a file's raw bytes."""
    try:
        document = canonical.loads(data)
    except (ValueError, UnicodeDecodeError) as error:
        return Result(Outcome.INVALID, Layer.SYNTAX, [str(error)])
    result = validate_document(kind, document, file_year=file_year, directory=directory)
    if check_canonical and result.outcome is Outcome.VALID:
        expected = canonical.write(kind, document).encode("utf-8")
        result.canonical = data == expected
        if not result.canonical:
            result.errors.append("not in canonical form (run `sonic-tools format --write`)")
    log.debug("validated %s: %s %s", kind, result.outcome, result.errors)
    return result
