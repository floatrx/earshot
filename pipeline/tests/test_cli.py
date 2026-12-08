import json
import subprocess
from types import SimpleNamespace

import pytest

from conftest import write_json
from earshot import cli, llm, telegram
from earshot.errors import StepError
from earshot.status import STEPS, Status


@pytest.fixture
def recorder(monkeypatch):
    """Replace every step with a recorder; tests can make one step fail."""
    calls, fail = [], {}

    def make(step):
        def run(d):
            calls.append(step)
            if fail.get(step):
                raise fail.pop(step)
        return run

    monkeypatch.setattr(cli, "STEP_FUNCS", {s: make(s) for s in STEPS})
    return SimpleNamespace(calls=calls, fail=fail)


def test_exit_75_on_retryable_and_resume_continues(meeting_dir, recorder):
    recorder.fail["transcribe"] = StepError("ConnectionError: reset by bot1:AAA", retryable=True)
    assert cli.main([str(meeting_dir)]) == 75
    st = json.loads((meeting_dir / "status.json").read_text())["steps"]
    assert st["encode"]["state"] == "done"
    assert st["transcribe"] == {**st["transcribe"], "state": "failed", "retryable": True}
    assert "AAA" not in st["transcribe"]["error"]
    assert recorder.calls == ["encode", "transcribe"]
    assert cli.main([str(meeting_dir)]) == 0
    assert recorder.calls == ["encode", "transcribe", *STEPS[1:]]   # encode not re-run


def test_non_retryable_exits_1(meeting_dir, recorder):
    recorder.fail["summary"] = ValueError("bad input")
    assert cli.main([str(meeting_dir)]) == 1
    step = Status.load(meeting_dir).steps["summary"]
    assert step["state"] == "failed" and step["retryable"] is False


def test_from_resets_later_steps(meeting_dir, recorder):
    assert cli.main([str(meeting_dir)]) == 0
    recorder.calls.clear()
    assert cli.main([str(meeting_dir), "--from", "summary"]) == 0
    assert recorder.calls == ["summary", "render", "telegram"]
    assert cli.main([str(meeting_dir), "--from", "bogus"]) == 64


def test_import_creates_inbox_meeting(tmp_path, monkeypatch):
    monkeypatch.setenv("EARSHOT_MEETINGS_ROOT", str(tmp_path / "Meetings"))
    monkeypatch.setenv("EARSHOT_OWNER", "Андрій")
    processed = []
    monkeypatch.setattr(cli, "process", lambda d, from_step=None: processed.append(d) or 0)
    src = tmp_path / "call.wav"
    subprocess.run(["ffmpeg", "-nostdin", "-v", "error", "-f", "lavfi", "-i", "sine", "-t", "1", str(src)], check=True)
    assert cli.main(["--import", str(src)]) == 0
    assert cli.main(["--import", str(src)]) == 0
    first, second = processed
    assert first.parent == tmp_path / "Meetings/Inbox" and first != second
    m = json.loads((first / "meeting.json").read_text())
    assert m["mode"] == "import" and m["project"] == "Inbox" and m["tracks"] == {"system": "system.wav"}
    assert m["ownerName"] == "Андрій" and m["endedAt"]
    assert (first / "system.wav").exists() and src.exists()      # copied, not moved


def test_import_into_named_project_bootstraps_project_json(tmp_path, monkeypatch):
    monkeypatch.setenv("EARSHOT_MEETINGS_ROOT", str(tmp_path / "Meetings"))
    monkeypatch.setattr(cli, "process", lambda d, from_step=None: 0)
    src = tmp_path / "call.m4a"
    subprocess.run(["ffmpeg", "-nostdin", "-v", "error", "-f", "lavfi", "-i", "sine", "-t", "1", str(src)], check=True)
    assert cli.main(["--import", str(src), "--project", "Test"]) == 0
    proj = json.loads((tmp_path / "Meetings/Test/project.json").read_text())
    assert proj == {"version": 1, "name": "Test", "people": [], "lastBundleIds": []}


def gen(path, spec, seconds):
    subprocess.run(["ffmpeg", "-nostdin", "-v", "error", "-y", "-f", "lavfi", "-i", spec, "-t", str(seconds),
                    "-ac", "1", "-ar", "48000", "-c:a", "pcm_s16le", str(path)], check=True)


def test_only_me_meeting_completes_without_badge(tmp_path, monkeypatch):
    d = tmp_path / "m"
    d.mkdir()
    gen(d / "mic.caf", "sine=frequency=300:sample_rate=48000", 3)
    gen(d / "system.caf", "anullsrc=r=48000:cl=mono", 3)
    write_json(d / "meeting.json", {
        "version": 1, "project": "Solo", "appName": "Zoom", "bundleId": "us.zoom.xos", "mode": "call",
        "startedAt": "2026-12-08T14:30:05+01:00", "endedAt": "2026-12-08T14:30:08+01:00",
        "tracks": {"mic": "mic.caf", "system": "system.caf"}, "trackStartOffsets": {"mic": 0.0, "system": 0.0},
        "ownerName": "Андрій"})
    sent_files = []

    def create(**kw):
        sent_files.append(kw["file"].name)
        return {"segments": [{"start": 0, "end": 2.5, "speaker": "A", "text": "нотатка для себе"}]}

    monkeypatch.setattr(cli, "make_client", lambda: SimpleNamespace(
        audio=SimpleNamespace(transcriptions=SimpleNamespace(create=create))))
    monkeypatch.setattr(llm, "run", lambda prompt, cwd, schema=None, tier="smart":
                        "**[00:00] Андрій:** нотатка для себе" if tier == "fast" else "# Зустріч\n\nсоло\n")
    monkeypatch.setattr(cli.render, "render", lambda d: None)
    monkeypatch.setattr(telegram.secrets, "telegram", lambda: None)
    assert cli.main([str(d)]) == 0
    st = Status.load(d)
    assert all(st.state(s) == "done" for s in STEPS) and st.unknownSpeakers == 0
    assert st.steps["telegram"].get("skipped") is True
    assert len(sent_files) == 1 and "mic" in sent_files[0]        # no API call for the silent system track
    assert (d / "summary.md").read_text().startswith("# Зустріч")
    assert "**[00:00] ME:** нотатка для себе" in (d / "transcript-raw.md").read_text()


def test_second_run_on_same_meeting_exits_75_without_running_steps(meeting_dir, recorder):
    with cli.meeting_lock(meeting_dir) as got:
        assert got
        assert cli.main([str(meeting_dir)]) == 75
    assert recorder.calls == []
    assert cli.main([str(meeting_dir)]) == 0          # lock released


def test_import_takes_duration_from_audio(tmp_path, monkeypatch):
    import os
    monkeypatch.setenv("EARSHOT_MEETINGS_ROOT", str(tmp_path / "Meetings"))
    monkeypatch.setattr(cli, "process", lambda d, from_step=None: 0)
    src = tmp_path / "call.m4a"
    subprocess.run(["ffmpeg", "-nostdin", "-v", "error", "-f", "lavfi", "-i", "sine", "-t", "90", str(src)], check=True)
    os.utime(src, (1_700_000_000, 1_700_000_000))          # file written when the call ended
    assert cli.main(["--import", str(src)]) == 0
    d = next((tmp_path / "Meetings/Inbox").iterdir())
    m = json.loads((d / "meeting.json").read_text())
    from datetime import datetime
    start, end = datetime.fromisoformat(m["startedAt"]), datetime.fromisoformat(m["endedAt"])
    assert abs((end - start).total_seconds() - 90) < 2
    assert abs(end.timestamp() - 1_700_000_000) < 2


def test_transcribe_reports_chunk_progress_in_status(meeting_dir, monkeypatch):
    seen = []
    monkeypatch.setattr(cli.audio, "is_empty", lambda p: False)
    monkeypatch.setattr(cli, "_chunks", lambda d, t: ["c0", "c1"] if t == "mic" else ["c0"])
    monkeypatch.setattr(cli, "make_client", lambda: object())

    def fake_track(track, chunks, work, client, on_chunk=None):
        for _ in chunks:
            seen.append(Status.load(meeting_dir).steps["transcribe"]["progress"])
            on_chunk()
        return []

    monkeypatch.setattr(cli.transcribe, "transcribe_track", fake_track)
    cli.step_transcribe(meeting_dir)
    assert seen == [{"done": 0, "total": 3}, {"done": 1, "total": 3}, {"done": 2, "total": 3}]
    assert Status.load(meeting_dir).steps["transcribe"]["progress"] == {"done": 3, "total": 3}


def test_help_exits_zero():
    assert cli.main(["--help"]) == 0


def test_tool_timeouts_are_retryable():
    assert cli._retryable(subprocess.TimeoutExpired(["ffmpeg"], 10))
