"""Rename speakers in the finished texts without any API call: a deterministic rewrite of the labels
written by the clean step (work/labels.json) into the current names and roles from speakers.json."""
from __future__ import annotations

import json
import re
from pathlib import Path

from .contracts import load_speakers
from .steps_text import _write, label, save_labels

WARNING = re.compile(r"\A> ⚠️ Учасники не розпізнані: \d+\n\n")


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

    # One pass for all names: renaming one at a time breaks a swap (A→B, then B→A turns both into A).
    renames: dict[str, str] = {}
    rows: dict[str, str] = {}
    for sid, old in old_labels.items():
        sp = by_id.get(sid)
        if sp is None:
            continue
        new = label(sid, speakers)
        if sp.role and not sp.unknown:
            rows[old] = f"| **{new}** | {sp.role} |"
        if new != old:
            renames[old] = new
    if summary is not None and rows:
        row = re.compile(r"^\|\s*(?:\*\*)?(" + "|".join(map(re.escape, sorted(rows, key=len, reverse=True)))
                         + r")(?:\*\*)?\s*\|[^|\n]*\|", re.MULTILINE)
        summary = row.sub(lambda m: rows[m.group(1)], summary)
    if renames:
        names = re.compile(r"(?<![\w])(" + "|".join(map(re.escape, sorted(renames, key=len, reverse=True)))
                           + r")(?![\w])")
        # Rows already carry their new names: protect them from the text rename.
        clean = names.sub(lambda m: renames[m.group(1)], clean)
        if summary is not None:
            new_rows = set(rows.values())
            summary = "\n".join(line if line in new_rows else names.sub(lambda m: renames[m.group(1)], line)
                                 for line in summary.split("\n"))

    _write(clean_path, clean)
    if summary is not None:
        summary = WARNING.sub("", summary)
        n = speakers.unknown_count
        _write(summary_path, (f"> ⚠️ Учасники не розпізнані: {n}\n\n" if n else "") + summary)
    save_labels(d, speakers)
    return True
