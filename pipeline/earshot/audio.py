"""Audio prep: CAF → m4a, silence detection, chunk planning and cutting. Every ffmpeg call gets -nostdin."""
from __future__ import annotations

import re
import subprocess
from dataclasses import dataclass
from pathlib import Path

from .contracts import load_meeting

MAX_CHUNK = 1200.0
WINDOW = 60.0
EMPTY_DB = -60.0


class AudioError(RuntimeError):
    pass


@dataclass
class Chunk:
    path: Path
    offset: float
    duration: float


def _run(args: list[str]) -> subprocess.CompletedProcess:
    p = subprocess.run(args, capture_output=True, text=True)
    if p.returncode != 0:
        raise AudioError(f"{args[0]} failed ({p.returncode}): {p.stderr.strip()[-400:]}")
    return p


def duration(path: Path) -> float:
    p = _run(["ffprobe", "-v", "error", "-show_entries", "format=duration", "-of", "csv=p=0", str(path)])
    try:
        return float(p.stdout.strip())
    except ValueError as e:
        raise AudioError(f"ffprobe: no duration for {Path(path).name}") from e


def _encode_m4a(src: Path, dst: Path) -> None:
    _run(["ffmpeg", "-nostdin", "-v", "error", "-y", "-i", str(src), "-ac", "1", "-ar", "48000",
          "-c:a", "aac", "-b:a", "64k", str(dst)])


def track_path(meeting_dir: Path, track: str) -> Path:
    """The encoded file of a track: `<track>.m4a`."""
    return Path(meeting_dir) / f"{track}.m4a"


def encode(meeting_dir: Path) -> None:
    """Convert each track to `<track>.m4a`; delete a CAF only once the m4a's duration checks out."""
    d = Path(meeting_dir)
    for track, name in load_meeting(d).tracks.items():
        src, dst = d / name, track_path(d, track)
        if src == dst:
            continue
        if not src.exists():
            if dst.exists():
                continue  # already encoded on an earlier run
            raise AudioError(f"missing track file {name}")
        _encode_m4a(src, dst)
        try:
            got = duration(dst)
        except AudioError as e:
            raise AudioError(f"encoded {dst.name} is unreadable; kept {name}") from e
        want = duration(src)
        if abs(got - want) > 0.5:
            raise AudioError(f"{dst.name} lasts {got:.1f}s, {name} lasts {want:.1f}s; kept {name}")
        if src.suffix.lower() == ".caf":
            src.unlink()


_SIL_START = re.compile(r"silence_start: (-?[\d.]+)")
_SIL_END = re.compile(r"silence_end: (-?[\d.]+)")


def detect_silences(path: Path, noise_db: int = -30, min_len: float = 0.5) -> list[tuple[float, float]]:
    p = _run(["ffmpeg", "-nostdin", "-hide_banner", "-i", str(path), "-af",
              f"silencedetect=noise={noise_db}dB:d={min_len}", "-f", "null", "-"])
    out: list[tuple[float, float]] = []
    start: float | None = None
    for line in p.stderr.splitlines():
        if m := _SIL_START.search(line):
            start = max(0.0, float(m.group(1)))
        elif (m := _SIL_END.search(line)) and start is not None:
            out.append((start, float(m.group(1))))
            start = None
    return out


def is_empty(path: Path) -> bool:
    p = _run(["ffmpeg", "-nostdin", "-hide_banner", "-i", str(path), "-af", "volumedetect", "-f", "null", "-"])
    m = re.search(r"mean_volume: (-?[\d.]+|-inf) dB", p.stderr)
    return m is None or m.group(1) == "-inf" or float(m.group(1)) < EMPTY_DB


def plan_cuts(duration: float, silences: list[tuple[float, float]], max_len: float = MAX_CHUNK,
              window: float = WINDOW) -> list[float]:
    """Cut points so no chunk exceeds max_len. Each cut is the midpoint of the silence nearest to
    the target, searched in [target - window, target]; with none there, a hard cut at the target."""
    mids = [(a + b) / 2 for a, b in silences]
    cuts: list[float] = []
    last = 0.0
    while duration - last > max_len:
        target = last + max_len
        near = [m for m in mids if target - window <= m <= target and m > last]
        cut = min(near, key=lambda m: target - m) if near else target
        cuts.append(round(cut, 3))
        last = cut
    return cuts


def cut(src: Path, cuts: list[float], out_dir: Path, stem: str = "chunk") -> list[Chunk]:
    """Cut `src` at `cuts` into mono 16 kHz 64 kbps mp3 chunks."""
    out_dir = Path(out_dir)
    out_dir.mkdir(parents=True, exist_ok=True)
    total = duration(src)
    bounds = [0.0, *cuts, total]
    chunks = []
    for i, (a, b) in enumerate(zip(bounds, bounds[1:])):
        path = out_dir / f"{stem}-{i}.mp3"
        _run(["ffmpeg", "-nostdin", "-v", "error", "-y", "-ss", f"{a:.3f}", "-t", f"{b - a:.3f}", "-i", str(src),
              "-ac", "1", "-ar", "16000", "-c:a", "libmp3lame", "-b:a", "64k", str(path)])
        chunks.append(Chunk(path=path, offset=a, duration=b - a))
    return chunks
