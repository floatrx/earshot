"""Text steps: name speakers, clean the transcript, write the summary."""
from __future__ import annotations

import json
import os
import re
from datetime import datetime
from pathlib import Path

from . import llm
from .contracts import Speakers, load_meeting, load_people, load_project, load_speakers, save_speakers
from .merge import render_lines, speakers_of, turns_of, write_raw
from .status import write_json_atomic
from .transcribe import load_segments, save_segments

PROMPTS = Path(__file__).parent / "prompts"
ROLES = ["Організатор", "Розробник", "TL", "PM", "Дизайнер", "QA", "Аналітик", "Клієнт", "Інше"]
SLICE = 1200.0
NAME_SCHEMA = {
    "type": "object",
    "properties": {"speakers": {"type": "array", "items": {
        "type": "object",
        "properties": {
            "id": {"type": "string"},
            "name": {"type": ["string", "null"]},
            "role": {"type": ["string", "null"], "enum": [*ROLES, None]},
            "confidence": {"type": "number"},
            "mergeInto": {"type": ["string", "null"]},
        },
        "required": ["id", "name", "role", "confidence", "mergeInto"],
        "additionalProperties": False,
    }}},
    "required": ["speakers"],
    "additionalProperties": False,
}


def _prompt(name: str, **values: str) -> str:
    return (PROMPTS / f"{name}.md").read_text(encoding="utf-8").format(**values)


def _write(path: Path, text: str) -> None:
    tmp = path.with_suffix(path.suffix + ".tmp")
    tmp.write_text(text, encoding="utf-8")
    os.replace(tmp, path)


def _segments_path(d: Path) -> Path:
    return d / "work" / "segments.json"


def _roster(d: Path) -> str:
    """Known people for the naming prompt: the project's roster (its roles win) plus the global directory."""
    path = d.parent / "project.json"
    project = load_project(path).people if path.exists() else []
    people = load_people(d.parent.parent)
    lines, seen = [], set()
    for p in project:
        t = next((t for t in people if t.matches(p.name)), None)
        role = p.role or (t.role if t else None)
        aliases = [a for a in (t.aliases if t else []) if a.strip().lower() != p.name.strip().lower()]
        lines.append(_roster_line(p.name, role, aliases))
        seen.add(p.name.strip().lower())
        if t:
            seen.add(t.name.strip().lower())
    for t in people:
        if t.name.strip().lower() not in seen:
            lines.append(_roster_line(t.name, t.role, t.aliases))
    return "\n".join(lines) or "(empty)"


def _roster_line(name: str, role: str | None, aliases: list[str]) -> str:
    extra = "; ".join(x for x in [role or "", ("also called " + ", ".join(aliases)) if aliases else ""] if x)
    return f"- {name} ({extra})" if extra else f"- {name}"


def label(sid: str, speakers: Speakers) -> str:
    sp = speakers.by_id().get(sid)
    if sid == "ME":
        return sp.name if sp and sp.name else "Я"
    if sp and sp.name and not sp.unknown:
        return sp.name
    n = sid[1:]
    return f"Спікер {chr(ord('A') + int(n) - 1)}" if n.isdigit() and 1 <= int(n) <= 26 else f"Спікер {sid}"


def write_raw_from_segments(d: Path) -> None:
    write_raw(d, turns_of(load_segments(_segments_path(d))))


def name(d: Path) -> None:
    """Guess names/roles of unconfirmed speakers; apply `mergeInto`. Confirmed speakers are never touched."""
    d = Path(d)
    meeting = load_meeting(d)
    old = load_speakers(d)
    targets = [s.id for s in old.speakers if s.id != "ME" and not s.confirmed]
    if not targets:
        return
    owner_note = (f"There is no `ME` here: this is an imported recording. {meeting.ownerName} may be one of the ids."
                  if meeting.mode == "import" else f"Never name anyone {meeting.ownerName} unless it is `ME`.")
    prompt = _prompt("name", owner=meeting.ownerName, owner_note=owner_note, roster=_roster(d), roles=", ".join(ROLES),
                     ids=", ".join(targets), transcript=(d / "transcript-raw.md").read_text(encoding="utf-8"))
    result = llm.run(prompt, d / "work", schema=NAME_SCHEMA, tier="smart")
    answers = {a["id"]: a for a in result.get("speakers", []) if a.get("id") in targets}

    old_by = old.by_id()
    segs = load_segments(_segments_path(d))
    for sid, a in answers.items():
        into = a.get("mergeInto")
        if into and into != sid and into in old_by:
            for s in segs:
                if s.speaker == sid:
                    s.speaker = into
    save_segments(_segments_path(d), segs)

    fresh = speakers_of(segs, meeting.ownerName)
    for sp in fresh.speakers:
        prev = old_by.get(sp.id)
        if prev:
            sp.name, sp.role, sp.confidence, sp.confirmed = prev.name, prev.role, prev.confidence, prev.confirmed
        a = answers.get(sp.id)
        if a and not sp.confirmed:
            sp.name = a.get("name") or None
            sp.role = a.get("role") if a.get("role") in ROLES else None
            sp.confidence = max(0.0, min(1.0, float(a.get("confidence") or 0.0)))
    save_speakers(d, fresh)
    write_raw_from_segments(d)


def _title(d: Path, what: str) -> str:
    m = load_meeting(d)
    return f"# {what} — {m.project} · {m.startedAt[:10]} · {m.appName}\n\n"


def clean(d: Path) -> None:
    """Clean the transcript in 20-minute slices, with names in place of ids."""
    d = Path(d)
    speakers = load_speakers(d)
    turns = turns_of(load_segments(_segments_path(d)))
    slices: dict[int, list] = {}
    for t in turns:
        slices.setdefault(int(t.start // SLICE), []).append(t)
    parts = []
    for key in sorted(slices):
        text = render_lines(slices[key], lambda sid: label(sid, speakers))
        out = llm.run(_prompt("clean", transcript=text), d / "work", tier="fast")
        parts.append(str(out).strip())
    _write(d / "transcript-clean.md", _title(d, "Транскрипт") + "\n\n".join(parts) + "\n")
    save_labels(d, speakers)


def save_labels(d: Path, speakers: Speakers) -> None:
    """The label each speaker carries in the written texts, so a later rename can find it (see relabel.py)."""
    labels = {s.id: label(s.id, speakers) for s in speakers.speakers}
    _write(d / "work" / "labels.json", json.dumps(labels, ensure_ascii=False, indent=1) + "\n")


def duration_label(d: Path) -> str:
    m = load_meeting(d)
    seconds = 0.0
    if m.endedAt:
        seconds = (datetime.fromisoformat(m.endedAt) - datetime.fromisoformat(m.startedAt)).total_seconds()
    if seconds <= 0:
        segs = load_segments(_segments_path(d))
        seconds = max((s.end for s in segs), default=0.0)
    return f"{round(seconds / 60)} хв"


def summary(d: Path) -> None:
    d = Path(d)
    m = load_meeting(d)
    speakers = load_speakers(d)
    lines = []
    for sp in speakers.speakers:
        who = label(sp.id, speakers)
        role = "власник запису" if sp.id == "ME" else (sp.role if sp.role and not sp.unknown else "невідомо")
        lines.append(f"  - {who} — {role}")
    note = (m.description or "").strip()
    context = f"- The owner's note about this call (context, not a source of facts): {note}\n" if note else ""
    context += marks_instruction(m.marks)
    prompt = _prompt("summary", project=m.project, date=m.startedAt[:10], duration=duration_label(d), app=m.appName,
                     participants="\n".join(lines),
                     owner_context=context,
                     example=(PROMPTS / "summary-example.md").read_text(encoding="utf-8"),
                     transcript=(d / "transcript-clean.md").read_text(encoding="utf-8"))
    text = str(llm.run(prompt, d / "work", tier="smart")).strip() + "\n"
    n = speakers.unknown_count
    if n:
        text = f"> ⚠️ Учасники не розпізнані: {n}\n\n" + text
    _write(d / "summary.md", text)
    save_topic(d, topic_of(text))


def mmss(seconds: float) -> str:
    s = max(0, int(seconds))
    return f"{s // 3600}:{s % 3600 // 60:02d}:{s % 60:02d}" if s >= 3600 else f"{s // 60:02d}:{s % 60:02d}"


def marks_instruction(marks: list[float] | None) -> str:
    """The owner's bookmarks (⌃⌥B while recording) as a summary instruction; empty without marks."""
    if not marks:
        return ""
    times = ", ".join(mmss(t) for t in sorted(marks))
    return ("- The owner bookmarked these moments as important while recording: " + times + ". Right after "
            "`## TL;DR`, add `## Позначені моменти`: one bullet per bookmark, `**[mm:ss]** — ` and what was said or "
            "decided in the ~30 seconds before it. Give these moments weight in «Задачі» and «Рішення».\n")


def topic_of(summary_md: str) -> str | None:
    """The short topic from the summary's title «Зустріч «<topic>» — …», or the bare title."""
    h1 = next((ln[2:].strip() for ln in summary_md.splitlines() if ln.startswith("# ")), None)
    if not h1:
        return None
    m = re.match(r"Зустріч\s+«(.+)»\s+—", h1)
    return (m.group(1) if m else h1).strip() or None


def save_topic(d: Path, topic: str | None) -> None:
    """Writes meeting.json.topic, keeping every other key (the app may have set a title meanwhile)."""
    path = Path(d) / "meeting.json"
    data = json.loads(path.read_text(encoding="utf-8"))
    if topic:
        data["topic"] = topic
    else:
        data.pop("topic", None)
    write_json_atomic(path, data)
