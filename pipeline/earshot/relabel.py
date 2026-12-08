"""Rename speakers in the finished texts without any API call: a deterministic rewrite of the labels
written by the clean step (work/labels.json) into the current names and roles from speakers.json."""
from __future__ import annotations

import json
import re
from pathlib import Path

from .contracts import load_speakers
from .steps_text import _write, label, save_labels

WARNING = re.compile(r"\A> ⚠️ Учасники не розпізнані: \d+\n\n")


def _word(name: str) -> re.Pattern:
    return re.compile(rf"(?<![\w]){re.escape(name)}(?![\w])")


def relabel(d: Path) -> bool:
    """Returns False when there is nothing written yet (the normal pipeline will use the new names)."""
    d = Path(d)
    labels_path = d / "work" / "labels.json"
    clean_path, summary_path = d / "transcript-clean.md", d / "summary.md"
    if not labels_path.exists() or not clean_path.exists():
        return False
    old_labels: dict[str, str] = json.loads(labels_path.read_text(encoding="utf-8"))
    speakers = load_speakers(d)
    by_id = speakers.by_id()
    clean = clean_path.read_text(encoding="utf-8")
    summary = summary_path.read_text(encoding="utf-8") if summary_path.exists() else None

    for sid, old in old_labels.items():
        sp = by_id.get(sid)
        if sp is None:
            continue
        new = label(sid, speakers)
        if summary is not None and sp.role and not sp.unknown:
            row = re.compile(rf"^\|\s*(\*\*)?{re.escape(old)}(\*\*)?\s*\|[^|\n]*\|", re.MULTILINE)
            summary = row.sub(lambda _m: f"| **{new}** | {sp.role} |", summary)
        if new == old:
            continue
        clean = _word(old).sub(new, clean)
        if summary is not None:
            summary = _word(old).sub(new, summary)

    _write(clean_path, clean)
    if summary is not None:
        summary = WARNING.sub("", summary)
        n = speakers.unknown_count
        _write(summary_path, (f"> ⚠️ Учасники не розпізнані: {n}\n\n" if n else "") + summary)
    save_labels(d, speakers)
    return True
