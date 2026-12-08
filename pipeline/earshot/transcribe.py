"""OpenAI diarized transcription per chunk, with a per-chunk cache and cross-chunk speaker linking."""
from __future__ import annotations

import base64
import json
import subprocess
from dataclasses import asdict, dataclass
from pathlib import Path

from . import usage
from .audio import Chunk, is_empty

MODEL = "gpt-4o-transcribe-diarize"
MAX_REF_SPEAKERS = 4
# The API takes 1.2–10 s; mp3 padding adds ~0.1 s, so keep a wide margin (a 10.0 s segment was rejected).
REF_MIN, REF_MAX = 3.0, 8.0
CLIP_MAX = 8.0
MIC_OTHER = "MIC?"  # a non-dominant label on the mic track: echo, unless merge proves otherwise


@dataclass
class Segment:
    start: float
    end: float
    speaker: str
    text: str
    source: str

    @property
    def length(self) -> float:
        return self.end - self.start


def save_segments(path: Path, segs: list[Segment]) -> None:
    """Atomic: a crash mid-write must not leave a truncated file that every later step trips on."""
    path = Path(path)
    tmp = path.with_suffix(path.suffix + ".tmp")
    tmp.write_text(json.dumps([asdict(s) for s in segs], ensure_ascii=False, indent=1), encoding="utf-8")
    tmp.replace(path)


def load_segments(path: Path) -> list[Segment]:
    return [Segment(**x) for x in json.loads(path.read_text(encoding="utf-8"))]


def _overlaps(a: Segment, b: Segment) -> bool:
    return a.start < b.end and b.start < a.end


def pick_refs(segs: list[Segment], limit: int = MAX_REF_SPEAKERS) -> list[Segment]:
    """For the speakers with the most talk time, the longest clean (no overlap) 3–10 s segment each."""
    talk: dict[str, float] = {}
    for s in segs:
        talk[s.speaker] = talk.get(s.speaker, 0.0) + s.length
    refs: list[Segment] = []
    for speaker in sorted(talk, key=lambda k: -talk[k]):
        clean = [s for s in segs if s.speaker == speaker and REF_MIN <= s.length <= REF_MAX
                 and not any(o.speaker != speaker and _overlaps(s, o) for o in segs)]
        if clean:
            refs.append(max(clean, key=lambda s: s.length))
        if len(refs) == limit:
            break
    return refs


def clip_data_url(chunks: list[Chunk], start: float, end: float) -> str:
    """Cut [start, end] (global seconds) out of the chunk that holds it, as an mp3 data URL."""
    chunk = next(c for c in chunks if c.offset <= start < c.offset + c.duration)
    if end - start > CLIP_MAX:  # keep the middle
        mid = (start + end) / 2
        start, end = mid - CLIP_MAX / 2, mid + CLIP_MAX / 2
    p = subprocess.run(["ffmpeg", "-nostdin", "-v", "error", "-ss", f"{start - chunk.offset:.3f}",
                        "-t", f"{end - start - 0.1:.3f}", "-i", str(chunk.path), "-f", "mp3", "pipe:1"],
                       capture_output=True, check=True)
    return "data:audio/mpeg;base64," + base64.b64encode(p.stdout).decode()


def _call(client, chunk: Chunk, refs: list[Segment], chunks: list[Chunk]) -> dict:
    kw: dict = {"model": MODEL, "response_format": "diarized_json", "chunking_strategy": "auto"}
    if refs:
        kw["known_speaker_names"] = [r.speaker for r in refs]
        kw["known_speaker_references"] = [clip_data_url(chunks, r.start, r.end) for r in refs]
    with open(chunk.path, "rb") as f:
        r = client.audio.transcriptions.create(file=f, **kw)
    return r.model_dump() if hasattr(r, "model_dump") else dict(r)


def _raw_segments(resp: dict) -> list[dict]:
    return [s for s in resp.get("segments") or [] if (s.get("text") or "").strip()]


def transcribe_track(track: str, chunks: list[Chunk], work: Path, client, on_chunk=None) -> list[Segment]:
    """Transcribe every chunk (cached at work/<track>-<i>.json) and return segments with global ids.

    system: chunk 1 labels become S1, S2, … in order of first appearance; later chunks are sent with
    references of the known speakers, a returned known name keeps its id, a new label gets the next id.
    mic: in each chunk the label with the most talk time is ME, any other label is MIC_OTHER.
    on_chunk() is called after each chunk is transcribed (or read from the cache), for progress.
    """
    work = Path(work)
    work.mkdir(parents=True, exist_ok=True)
    out: list[Segment] = []
    next_id = 1
    for i, chunk in enumerate(chunks):
        cache = work / f"{track}-{i}.json"
        if cache.exists():
            resp = json.loads(cache.read_text(encoding="utf-8"))
        else:
            if is_empty(chunk.path):
                resp = {"segments": [], "empty": True}
            else:
                refs = pick_refs(out) if track == "system" else []
                resp = _call(client, chunk, refs, chunks)
                usage.transcription(work, MODEL, chunk.duration)
            tmp = cache.with_suffix(".tmp")
            tmp.write_text(json.dumps(resp, ensure_ascii=False, indent=1), encoding="utf-8")
            tmp.replace(cache)
        raw = _raw_segments(resp)
        if track == "mic":
            talk: dict[str, float] = {}
            for s in raw:
                talk[s["speaker"]] = talk.get(s["speaker"], 0.0) + s["end"] - s["start"]
            me = max(talk, key=talk.get) if talk else None
            mapping = {label: ("ME" if label == me else MIC_OTHER) for label in talk}
        else:
            known = {s.speaker for s in out}
            mapping = {}
            for s in raw:
                label = s["speaker"]
                if label in mapping:
                    continue
                if label in known:
                    mapping[label] = label
                else:
                    mapping[label] = f"S{next_id}"
                    next_id += 1
        if on_chunk:
            on_chunk()
        for s in raw:
            out.append(Segment(start=round(s["start"] + chunk.offset, 3), end=round(s["end"] + chunk.offset, 3),
                               speaker=mapping[s["speaker"]], text=s["text"].strip(), source=track))
    return out
