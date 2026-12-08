"""status.json: the pipeline's step state machine."""
from __future__ import annotations

import json
import os
from dataclasses import dataclass, field
from datetime import datetime
from pathlib import Path

from .secrets import redact

STEPS = ["encode", "transcribe", "merge", "clean", "summary", "render", "telegram"]
STATES = {"pending", "running", "done", "failed"}
VERSION = 1


def now_iso() -> str:
    return datetime.now().astimezone().isoformat(timespec="seconds")


def write_json_atomic(path: Path, data: dict) -> None:
    tmp = path.with_suffix(path.suffix + ".tmp")
    tmp.write_text(json.dumps(data, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    os.replace(tmp, path)


@dataclass
class Status:
    dir: Path
    steps: dict[str, dict] = field(default_factory=dict)
    unknownSpeakers: int = 0
    telegramSentVersion: int = 0
    # Files of the version being sent that already went out, so a retry never sends them twice.
    telegramSentFiles: list[str] = field(default_factory=list)

    @classmethod
    def load(cls, meeting_dir: Path) -> "Status":
        meeting_dir = Path(meeting_dir)
        path = meeting_dir / "status.json"
        st = cls(dir=meeting_dir)
        if path.exists():
            data = json.loads(path.read_text(encoding="utf-8"))
            if data.get("version") != VERSION:
                raise ValueError(f"status.json: unsupported version {data.get('version')!r}")
            st.steps = data.get("steps", {})
            st.unknownSpeakers = data.get("unknownSpeakers", 0)
            st.telegramSentVersion = data.get("telegramSentVersion", 0)
            st.telegramSentFiles = list(data.get("telegramSentFiles", []))
        for step in STEPS:
            st.steps.setdefault(step, {"state": "pending"})
        return st

    def state(self, step: str) -> str:
        return self.steps[step]["state"]

    def mark(self, step: str, state: str, error: str | None = None, retryable: bool | None = None,
             **extra) -> None:
        if step not in STEPS or state not in STATES:
            raise ValueError(f"bad step/state: {step}/{state}")
        entry: dict = {"state": state, "at": now_iso()}
        if error is not None:
            entry["error"] = redact(error)
        if retryable is not None:
            entry["retryable"] = retryable
        entry.update(extra)
        self.steps[step] = entry
        self.save()

    def first_pending(self) -> str | None:
        return next((s for s in STEPS if self.state(s) != "done"), None)

    def reset_from(self, step: str) -> None:
        for s in STEPS[STEPS.index(step):]:
            self.steps[s] = {"state": "pending"}
        self.save()

    def save(self) -> None:
        write_json_atomic(self.dir / "status.json", {
            "version": VERSION, "steps": {s: self.steps[s] for s in STEPS},
            "unknownSpeakers": self.unknownSpeakers, "telegramSentVersion": self.telegramSentVersion,
            "telegramSentFiles": self.telegramSentFiles,
        })
