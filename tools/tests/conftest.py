"""Shared test helpers: where the repository's fixtures live."""

from __future__ import annotations

import json
from pathlib import Path
from typing import Any

import pytest

from sonic_tools.paths import fixtures_dir


def load_json(path: Path) -> Any:
    return json.loads(path.read_text(encoding="utf-8"))


@pytest.fixture(scope="session")
def fixtures() -> Path:
    return fixtures_dir()
