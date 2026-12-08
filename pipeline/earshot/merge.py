"""Merge the mic and system tracks into turns, a draft speakers.json and transcript-raw.md."""
from __future__ import annotations

import os
from dataclasses import dataclass, replace
from pathlib import Path

from .contracts import Sample, Speaker, Speakers
from .transcribe import MIC_OTHER, Segment

JOIN_GAP = 1.5
ECHO_OVERLAP = 0.5
SAMPLE_MIN, SAMPLE_MAX, SAMPLE_COUNT = 3.0, 12.0, 4


@dataclass
class Turn:
    start: float
    end: float
    speaker: str
    text: str


def _overlap(a: Segment, b: Segment) -> float:
    return max(0.0, min(a.end, b.end) - max(a.start, b.start))


def combine(mic: list[Segment], system: list[Segment], offsets: dict[str, float]) -> list[Segment]:
    """Shift each track by its start offset, drop mic echo, and sort by start."""
    def shift(segs: list[Segment], track: str) -> list[Segment]:
        d = offsets.get(track, 0.0)
        return [replace(s, start=round(s.start + d, 3), end=round(s.end + d, 3)) for s in segs]

    sys_segs = shift(system, "system")
    kept: list[Segment] = []
    for s in shift(mic, "mic"):
        if s.speaker == MIC_OTHER:
            covered = sum(_overlap(s, o) for o in sys_segs)
            if s.length > 0 and covered / s.length > ECHO_OVERLAP:
                continue
            s = replace(s, speaker="ME")
        kept.append(s)
    return sorted(kept + sys_segs, key=lambda s: s.start)


def turns_of(segs: list[Segment]) -> list[Turn]:
    out: list[Turn] = []
    for s in sorted(segs, key=lambda s: s.start):
        last = out[-1] if out else None
        if last and last.speaker == s.speaker and s.start - last.end < JOIN_GAP:
            last.end = max(last.end, s.end)
            last.text = f"{last.text} {s.text}"
        else:
            out.append(Turn(s.start, s.end, s.speaker, s.text))
    return out


def _samples(segs: list[Segment]) -> list[Sample]:
    cands = sorted((s for s in segs if SAMPLE_MIN <= s.length <= SAMPLE_MAX), key=lambda s: -s.length)
    if not cands:
        return []
    span = max(s.end for s in segs) - min(s.start for s in segs)
    gap = span / (SAMPLE_COUNT * 2)
    chosen: list[Segment] = []
    for s in cands:  # longest first, but spread over the meeting
        if all(abs(s.start - c.start) >= gap for c in chosen):
            chosen.append(s)
        if len(chosen) == SAMPLE_COUNT:
            break
    for s in cands:  # top up if spreading left gaps
        if len(chosen) == SAMPLE_COUNT:
            break
        if s not in chosen:
            chosen.append(s)
    return [Sample(s.start, s.end, s.text) for s in sorted(chosen, key=lambda s: s.start)]


def speakers_of(segs: list[Segment], owner: str) -> Speakers:
    ids = sorted({s.speaker for s in segs}, key=lambda i: (i != "ME", int(i[1:]) if i[1:].isdigit() else 0))
    out = []
    for sid in ids:
        mine = [s for s in segs if s.speaker == sid]
        talk = round(sum(s.length for s in mine), 1)
        if sid == "ME":
            out.append(Speaker(id="ME", source="mic", name=owner, role=None, confidence=1.0, confirmed=True,
                               talkSeconds=talk, samples=[]))
        else:
            out.append(Speaker(id=sid, source="system", name=None, role=None, confidence=0.0, confirmed=False,
                               talkSeconds=talk, samples=_samples(mine)))
    return Speakers(speakers=out)


def build(mic: list[Segment], system: list[Segment], offsets: dict[str, float],
          owner: str) -> tuple[list[Turn], Speakers]:
    segs = combine(mic, system, offsets)
    return turns_of(segs), speakers_of(segs, owner)


def stamp(t: float) -> str:
    t = int(t)
    h, m, s = t // 3600, t % 3600 // 60, t % 60
    return f"{h}:{m:02d}:{s:02d}" if h else f"{m:02d}:{s:02d}"


def render_lines(turns: list[Turn], label=lambda sid: sid) -> str:
    return "\n\n".join(f"**[{stamp(t.start)}] {label(t.speaker)}:** {t.text}" for t in turns) + "\n"


def write_raw(meeting_dir: Path, turns: list[Turn]) -> None:
    path = Path(meeting_dir) / "transcript-raw.md"
    tmp = path.with_suffix(".md.tmp")
    tmp.write_text(render_lines(turns), encoding="utf-8")
    os.replace(tmp, path)
