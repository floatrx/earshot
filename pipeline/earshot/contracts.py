"""Strict loaders for the JSON files shared with the app (§ File contracts, version 1)."""
from __future__ import annotations

import json
from dataclasses import asdict, dataclass, field, fields
from pathlib import Path
from typing import Any

from .status import write_json_atomic

VERSION = 1
UNKNOWN_CONFIDENCE = 0.7
MIN_TALK_SECONDS = 3.0  # shorter is a diarization blip, not a participant to name


class ContractError(ValueError):
    pass


def _read(path: Path, default_name: str) -> tuple[dict, Path]:
    path = Path(path)
    if path.is_dir():
        path = path / default_name
    try:
        data = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError) as e:
        raise ContractError(f"{path.name}: {e}") from e
    if not isinstance(data, dict) or data.get("version") != VERSION:
        raise ContractError(f"{path.name}: unsupported version {data.get('version') if isinstance(data, dict) else None!r}")
    return data, path


def _build(cls, data: dict, where: str, optional: set[str] = frozenset()):
    names = {f.name for f in fields(cls)}
    unknown = set(data) - names
    if unknown:
        raise ContractError(f"{where}: unknown keys {sorted(unknown)}")
    missing = names - set(data) - optional
    if missing:
        raise ContractError(f"{where}: missing keys {sorted(missing)}")
    return cls(**data)


@dataclass
class Person:
    name: str
    role: str | None = None
    note: str = ""
    avatar: int | None = None   # a face index chosen in the app; wins over the name hash


@dataclass
class Teammate:
    """One person in the meetings root's `people.json`: the same face and default role in every project."""
    name: str
    avatar: int | None = None
    role: str | None = None
    aliases: list[str] = field(default_factory=list)

    def matches(self, name: str) -> bool:
        key = name.strip().lower()
        return key == self.name.strip().lower() or key in {a.strip().lower() for a in self.aliases}


@dataclass
class Project:
    version: int
    name: str
    people: list[Person] = field(default_factory=list)
    lastBundleIds: list[str] = field(default_factory=list)
    icon: str | None = None    # an SF Symbol name, app-only
    color: str | None = None   # a palette key, app-only


@dataclass
class Meeting:
    version: int
    project: str
    appName: str
    bundleId: str
    mode: str
    startedAt: str
    tracks: dict[str, str]
    trackStartOffsets: dict[str, float]
    ownerName: str
    endedAt: str | None = None
    title: str | None = None        # set by the user in the app; wins over topic
    description: str | None = None  # the user's note; context for the summary
    topic: str | None = None        # taken from the summary's title by the pipeline
    marks: list[float] | None = None  # seconds the owner bookmarked as important while recording

    @property
    def display_title(self) -> str:
        return self.title or self.topic or self.appName


@dataclass
class Sample:
    start: float
    end: float
    text: str


@dataclass
class Speaker:
    id: str
    source: str
    name: str | None
    role: str | None
    confidence: float
    confirmed: bool
    talkSeconds: float
    samples: list[Sample] = field(default_factory=list)

    @property
    def unknown(self) -> bool:
        return (not self.confirmed and self.confidence < UNKNOWN_CONFIDENCE
                and self.talkSeconds >= MIN_TALK_SECONDS)


@dataclass
class Speakers:
    version: int = VERSION
    speakers: list[Speaker] = field(default_factory=list)

    def by_id(self) -> dict[str, Speaker]:
        return {s.id: s for s in self.speakers}

    @property
    def unknown_count(self) -> int:
        return sum(1 for s in self.speakers if s.unknown)


def load_project(path: Path) -> Project:
    data, p = _read(path, "project.json")
    people = [_build(Person, x, f"{p.name}.people", {"role", "note", "avatar"}) for x in data.get("people", [])]
    return _build(Project, {**data, "people": people}, p.name, {"people", "lastBundleIds", "icon", "color"})


def load_people(meetings_root: Path) -> list[Teammate]:
    """The directory of people; a missing file is an empty directory."""
    path = Path(meetings_root) / "people.json"
    if not path.exists():
        return []
    data, p = _read(path, "people.json")
    out = [_build(Teammate, x, f"{p.name}.people", {"avatar", "role", "aliases"}) for x in data.get("people", [])]
    _build(_PeopleFile, {**data, "people": out}, p.name)
    return out


@dataclass
class _PeopleFile:
    version: int
    people: list


def load_meeting(path: Path) -> Meeting:
    data, p = _read(path, "meeting.json")
    m = _build(Meeting, data, p.name, {"endedAt", "title", "description", "topic", "marks"})
    if m.mode not in ("call", "manual", "import"):
        raise ContractError(f"{p.name}: bad mode {m.mode!r}")
    if "system" not in m.tracks:
        raise ContractError(f"{p.name}: tracks.system is required")
    return m


def load_speakers(meeting_dir: Path) -> Speakers:
    data, p = _read(meeting_dir, "speakers.json")
    out = []
    for x in data.get("speakers", []):
        samples = [_build(Sample, s, f"{p.name}.samples") for s in x.get("samples", [])]
        out.append(_build(Speaker, {**x, "samples": samples}, f"{p.name}.speakers", {"samples"}))
    return _build(Speakers, {**data, "speakers": out}, p.name)


def save_speakers(meeting_dir: Path, sp: Speakers) -> None:
    write_json_atomic(Path(meeting_dir) / "speakers.json", asdict(sp))


def to_dict(obj: Any) -> dict:
    return asdict(obj)
