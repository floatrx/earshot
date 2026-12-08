import subprocess
from pathlib import Path

import pytest

from conftest import write_json
from earshot import audio


def gen(path: Path, spec: str, seconds: float) -> Path:
    """Generate audio with ffmpeg's lavfi sources (no binary fixtures in git)."""
    subprocess.run(["ffmpeg", "-nostdin", "-v", "error", "-y", "-f", "lavfi", "-i", spec, "-t", str(seconds),
                    "-ac", "1", "-ar", "48000", "-c:a", "pcm_s16le", str(path)], check=True)
    return path


def test_plan_cuts_picks_silence_midpoint_nearest_target():
    # Target 1200; silences with midpoints 1150 and 1190 (and one beyond the target) → 1190.
    silences = [(1140, 1160), (1188, 1192), (1210, 1230)]
    assert audio.plan_cuts(2000, silences) == [1190]


def test_plan_cuts_hard_cut_without_silence():
    # Only silence is 100 s before the target → outside the 60 s window → hard cut at 1200, then 2400.
    assert audio.plan_cuts(3000, [(1090, 1110)]) == [1200, 2400]


def test_plan_cuts_next_target_counts_from_previous_cut():
    assert audio.plan_cuts(2500, [(1170, 1190)]) == [1180, 2380]


def test_plan_cuts_short_file_single_chunk():
    assert audio.plan_cuts(900, [(100, 200)]) == []
    assert audio.plan_cuts(1200, []) == []


def test_detect_silences_and_cut(tmp_path):
    a = gen(tmp_path / "a.wav", "sine=frequency=440:sample_rate=48000", 3)
    s = gen(tmp_path / "s.wav", "anullsrc=r=48000:cl=mono", 2)
    src = tmp_path / "mix.wav"
    subprocess.run(["ffmpeg", "-nostdin", "-v", "error", "-y", "-i", str(a), "-i", str(s), "-i", str(a),
                    "-filter_complex", "[0][1][2]concat=n=3:v=0:a=1", str(src)], check=True)
    sil = audio.detect_silences(src)
    assert len(sil) == 1 and abs(sil[0][0] - 3) < 0.1 and abs(sil[0][1] - 5) < 0.1
    chunks = audio.cut(src, [4.0], tmp_path / "chunks")
    assert [c.offset for c in chunks] == [0.0, 4.0]
    assert abs(chunks[0].duration - 4) < 0.1 and abs(chunks[1].duration - 4) < 0.1
    assert all(c.path.suffix == ".mp3" and c.path.exists() for c in chunks)


def test_silent_track_detected_as_empty(tmp_path):
    assert audio.is_empty(gen(tmp_path / "quiet.wav", "anullsrc=r=48000:cl=mono", 2))
    assert not audio.is_empty(gen(tmp_path / "tone.wav", "sine=frequency=300:sample_rate=48000", 2))


def _meeting(d: Path, tracks: dict) -> None:
    write_json(d / "meeting.json", {
        "version": 1, "project": "T", "appName": "Zoom", "bundleId": "us.zoom.xos", "mode": "call",
        "startedAt": "2026-12-08T14:30:05+01:00", "tracks": tracks,
        "trackStartOffsets": {k: 0.0 for k in tracks}, "ownerName": "Me"})


def test_encode_converts_and_deletes_caf(tmp_path):
    gen(tmp_path / "mic.caf", "sine=frequency=300:sample_rate=48000", 2)
    gen(tmp_path / "system.caf", "sine=frequency=500:sample_rate=48000", 2)
    _meeting(tmp_path, {"mic": "mic.caf", "system": "system.caf"})
    audio.encode(tmp_path)
    for t in ("mic", "system"):
        assert not (tmp_path / f"{t}.caf").exists()
        assert abs(audio.duration(tmp_path / f"{t}.m4a") - 2) < 0.5
    assert audio.track_path(tmp_path, "system") == tmp_path / "system.m4a"


def test_encode_keeps_caf_when_m4a_broken(tmp_path, monkeypatch):
    gen(tmp_path / "system.caf", "sine=frequency=500:sample_rate=48000", 2)
    _meeting(tmp_path, {"system": "system.caf"})
    monkeypatch.setattr(audio, "_encode_m4a", lambda src, dst: dst.write_bytes(b"not audio"))
    with pytest.raises(audio.AudioError):
        audio.encode(tmp_path)
    assert (tmp_path / "system.caf").exists()


def test_encode_is_idempotent_when_m4a_exists(tmp_path):
    gen(tmp_path / "system.caf", "sine=frequency=500:sample_rate=48000", 2)
    _meeting(tmp_path, {"system": "system.caf"})
    audio.encode(tmp_path)
    audio.encode(tmp_path)  # CAF gone, m4a present: nothing to do
    assert (tmp_path / "system.m4a").exists()
