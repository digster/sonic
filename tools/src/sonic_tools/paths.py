"""Locating the repository's ``schema/`` and fixture folders."""

from __future__ import annotations

import os
from pathlib import Path

_MARKER = Path("schema") / "common.schema.json"


def repo_root() -> Path:
    """The Sonic repository root.

    ``SONIC_REPO_ROOT`` wins when set. Otherwise the first folder, walking up
    from the working directory and then from this file, that holds
    ``schema/common.schema.json``.
    """
    override = os.environ.get("SONIC_REPO_ROOT")
    if override:
        return Path(override).resolve()
    for start in (Path.cwd(), Path(__file__).resolve()):
        for folder in (start, *start.parents):
            if (folder / _MARKER).is_file():
                return folder
    raise FileNotFoundError(
        "cannot find the Sonic repository (schema/common.schema.json); "
        "run from inside it or set SONIC_REPO_ROOT"
    )


def schema_dir() -> Path:
    return repo_root() / "schema"


def fixtures_dir() -> Path:
    return schema_dir() / "fixtures"
