"""Participant faces: a bundled Notionists set, picked by a stable name hash (same algorithm in the app)."""
from __future__ import annotations

import base64
from functools import cache
from pathlib import Path

from .contracts import Person, Teammate

COUNT = 64
DIR = Path(__file__).parent / "assets" / "avatars"


def _key(name: str) -> str:
    return name.strip().lower()


def index_for(name: str) -> int:
    """FNV-1a 32-bit over the UTF-8 of the trimmed, lowercased name, modulo COUNT."""
    h = 2166136261
    for b in _key(name).encode("utf-8"):
        h = ((h ^ b) * 16777619) & 0xFFFFFFFF
    return h % COUNT


def face_for(name: str, roster: list[Person], people: list[Teammate] = ()) -> int:
    """The directory's face wins, then an older per-project choice, then the name hash."""
    for t in people:
        if t.matches(name) and t.avatar is not None:
            return t.avatar % COUNT
    for p in roster:
        if _key(p.name) == _key(name) and p.avatar is not None:
            return p.avatar % COUNT
    return index_for(name)


def svg_path(i: int) -> Path:
    return DIR / f"{i:02d}.svg"


@cache
def data_url(i: int) -> str:
    return "data:image/svg+xml;base64," + base64.b64encode(svg_path(i).read_bytes()).decode("ascii")
