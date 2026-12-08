"""earshot-process: run the pipeline steps for one meeting folder, or import an audio file first.

Exit codes: 0 done · 75 a retryable failure (network, 5xx, 429, timeout) · 1 a permanent failure · 64 usage.
"""
from __future__ import annotations

import argparse
import contextlib
import subprocess
import fcntl
import json
import os
import pwd
import shutil
import sys
from dataclasses import replace
from datetime import datetime, timedelta
from pathlib import Path

from . import audio, relabel, render, secrets, steps_text, telegram, transcribe
from .contracts import load_meeting, load_speakers, save_speakers
from .errors import StepError
from .merge import combine, speakers_of
from .status import STEPS, Status, now_iso, write_json_atomic

EXIT_OK, EXIT_FAIL, EXIT_USAGE, EXIT_RETRY = 0, 1, 64, 75


def make_client():
    from openai import OpenAI
    return OpenAI(api_key=secrets.openai_key(), max_retries=2, timeout=900)


# --- steps -------------------------------------------------------------------------------------------

def step_encode(d: Path) -> None:
    audio.encode(d)


def _chunks(d: Path, track: str) -> list[audio.Chunk]:
    """The chunk plan is cached so a resume cuts exactly the same chunks."""
    plan = d / "work" / f"{track}-chunks.json"
    if plan.exists():
        chunks = [audio.Chunk(Path(c["path"]), c["offset"], c["duration"]) for c in json.loads(plan.read_text())]
        if all(c.path.exists() for c in chunks):
            return chunks
    src = audio.track_path(d, track)
    cuts = audio.plan_cuts(audio.duration(src), audio.detect_silences(src))
    chunks = audio.cut(src, cuts, d / "work" / "chunks", stem=track)
    write_json_atomic(plan, [{"path": str(c.path), "offset": c.offset, "duration": c.duration} for c in chunks])
    return chunks


def step_transcribe(d: Path) -> None:
    work = d / "work"
    work.mkdir(exist_ok=True)
    client = None
    tracks = [t for t in load_meeting(d).tracks if not audio.is_empty(audio.track_path(d, t))]
    plans = {t: _chunks(d, t) for t in tracks}
    progress = {"done": 0, "total": sum(len(c) for c in plans.values())}

    def report() -> None:
        # The app shows "Розпізнавання done/total"; the API gives no finer progress than a chunk.
        Status.load(d).mark("transcribe", "running", progress=dict(progress))

    def chunk_done() -> None:
        progress["done"] += 1
        report()

    report()
    for track in load_meeting(d).tracks:
        if track in plans:
            client = client or make_client()
            segs = transcribe.transcribe_track(track, plans[track], work, client, on_chunk=chunk_done)
        else:
            segs = []
        transcribe.save_segments(work / f"{track}-segments.json", segs)


def _update_unknown(d: Path) -> None:
    st = Status.load(d)
    st.unknownSpeakers = load_speakers(d).unknown_count
    st.save()


def step_merge(d: Path) -> None:
    m = load_meeting(d)
    work = d / "work"
    seg = {t: transcribe.load_segments(work / f"{t}-segments.json") for t in m.tracks}
    segs = combine(seg.get("mic", []), seg.get("system", []), m.trackStartOffsets)
    transcribe.save_segments(work / "segments.json", segs)
    fresh = speakers_of(segs, m.ownerName)
    if (d / "speakers.json").exists():  # keep the user's confirmations across a re-transcribe
        old = load_speakers(d).by_id()
        fresh.speakers = [replace(s, name=old[s.id].name, role=old[s.id].role, confidence=old[s.id].confidence,
                                  confirmed=True) if s.id in old and old[s.id].confirmed else s
                          for s in fresh.speakers]
    save_speakers(d, fresh)
    steps_text.write_raw_from_segments(d)
    _update_unknown(d)


def step_clean(d: Path) -> None:
    steps_text.name(d)
    _update_unknown(d)
    steps_text.clean(d)


def step_summary(d: Path) -> None:
    steps_text.summary(d)


def step_render(d: Path) -> None:
    render.render(d)


def step_telegram(d: Path) -> str:
    return telegram.send(d, rerun=Status.load(d).telegramSentVersion > 0)


STEP_FUNCS = {"encode": step_encode, "transcribe": step_transcribe, "merge": step_merge, "clean": step_clean,
              "summary": step_summary, "render": step_render, "telegram": step_telegram}


# --- runner ------------------------------------------------------------------------------------------

def _retryable(e: BaseException) -> bool:
    if isinstance(e, StepError):
        return e.retryable
    try:
        import openai
        if isinstance(e, (openai.APIConnectionError, openai.RateLimitError, openai.InternalServerError)):
            return True
        if isinstance(e, openai.APIStatusError):
            return e.status_code >= 500
    except ImportError:
        pass
    # A tool that timed out (ffmpeg, Chrome) is worth another try, like a network timeout.
    return isinstance(e, (TimeoutError, ConnectionError, subprocess.TimeoutExpired))


@contextlib.contextmanager
def meeting_lock(d: Path):
    """An exclusive, non-blocking lock per meeting, so the app and a terminal never run it twice."""
    work = Path(d) / "work"
    work.mkdir(exist_ok=True)
    with open(work / "pipeline.lock", "w") as fh:
        try:
            fcntl.flock(fh, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            yield False
            return
        try:
            yield True
        finally:
            fcntl.flock(fh, fcntl.LOCK_UN)


def process(d: Path, from_step: str | None = None, relabel_only: bool = False) -> int:
    with meeting_lock(d) as locked:
        if not locked:
            print("earshot: this meeting is already being processed", file=sys.stderr)
            return EXIT_RETRY
        d = Path(d)
        if relabel_only and relabel.relabel(d):
            # Names changed after the texts were written: no API call, just new PDFs.
            _update_unknown(d)
            st = Status.load(d)
            if st.state("render") == "done":
                st.reset_from("render")
        return _process(d, from_step)


def _process(d: Path, from_step: str | None) -> int:
    st = Status.load(d)
    if from_step:
        st.reset_from(from_step)
    while (step := Status.load(d).first_pending()) is not None:
        Status.load(d).mark(step, "running")
        print(f"earshot: {step} …", flush=True)
        try:
            result = STEP_FUNCS[step](d)
        except Exception as e:  # every failure is recorded, redacted, and mapped to an exit code
            retry = _retryable(e)
            Status.load(d).mark(step, "failed", error=f"{type(e).__name__}: {e}", retryable=retry)
            print(secrets.redact(f"earshot: {step} failed: {type(e).__name__}: {e}"), file=sys.stderr)
            return EXIT_RETRY if retry else EXIT_FAIL
        Status.load(d).mark(step, "done", **({"skipped": True} if result == "skipped" else {}))
    print("earshot: done", flush=True)
    return EXIT_OK


# --- import ------------------------------------------------------------------------------------------

def meetings_root() -> Path:
    return Path(os.environ.get("EARSHOT_MEETINGS_ROOT") or Path.home() / "Meetings")


def owner_name() -> str:
    env = os.environ.get("EARSHOT_OWNER")
    if env:
        return env
    gecos = pwd.getpwuid(os.getuid()).pw_gecos.split(",")[0].strip()
    return gecos.split()[0] if gecos else "Я"


def unique_dir(parent: Path, name: str) -> Path:
    d, n = parent / name, 2
    while d.exists():
        d, n = parent / f"{name} ({n})", n + 1
    return d


def import_audio(src: Path, project: str | None) -> Path:
    project = project or "Inbox"
    pdir = meetings_root() / project
    pdir.mkdir(parents=True, exist_ok=True)
    if project != "Inbox" and not (pdir / "project.json").exists():
        write_json_atomic(pdir / "project.json", {"version": 1, "name": project, "people": [], "lastBundleIds": []})
    # The file was last written when the call ended; its audio length gives the start.
    ended = datetime.fromtimestamp(src.stat().st_mtime).astimezone()
    started = ended - timedelta(seconds=audio.duration(src))
    d = unique_dir(pdir, f"{started:%Y-%m-%d %H%M} Імпорт")
    d.mkdir()
    name = f"system{src.suffix.lower()}"
    shutil.copy2(src, d / name)
    write_json_atomic(d / "meeting.json", {
        "version": 1, "project": project, "appName": "Імпорт", "bundleId": "", "mode": "import",
        "startedAt": started.isoformat(timespec="seconds"), "endedAt": ended.isoformat(timespec="seconds"),
        "tracks": {"system": name}, "trackStartOffsets": {"system": 0.0}, "ownerName": owner_name()})
    return d


def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser(prog="earshot-process")
    ap.add_argument("meeting_dir", nargs="?", type=Path)
    ap.add_argument("--from", dest="from_step")
    ap.add_argument("--import", dest="import_file", type=Path)
    ap.add_argument("--project")
    ap.add_argument("--relabel", action="store_true", help="rename speakers in the written texts, then re-render")
    try:
        args = ap.parse_args(argv)
    except SystemExit as e:
        return 0 if e.code == 0 else EXIT_USAGE   # --help is not a usage error
    if args.from_step and args.from_step not in STEPS:
        print(f"earshot: --from must be one of {', '.join(STEPS)}", file=sys.stderr)
        return EXIT_USAGE
    if args.import_file:
        if not args.import_file.is_file():
            print(f"earshot: no such file {args.import_file}", file=sys.stderr)
            return EXIT_USAGE
        d = import_audio(args.import_file.resolve(), args.project)
        print(f"earshot: imported → {d}", flush=True)
        return process(d)
    if not args.meeting_dir or not (args.meeting_dir / "meeting.json").exists():
        ap.print_usage(sys.stderr)
        return EXIT_USAGE
    return process(args.meeting_dir, args.from_step, relabel_only=args.relabel)


if __name__ == "__main__":
    sys.exit(main())
