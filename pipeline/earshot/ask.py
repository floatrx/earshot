"""earshot-ask: answer a question about one call or a whole project with `claude -p` or `codex exec`.

The question comes on stdin. The answer streams to stdout as it arrives, and both turns are appended to the
chat file when it completes. Exit codes: 0 done, 75 retryable, 1 failed (message on stderr).
"""
from __future__ import annotations

import argparse
import json
import os
import signal
import subprocess
import sys
import tempfile
import threading
from pathlib import Path

from . import claude, usage
from .secrets import redact
from .contracts import ContractError, load_meeting, load_people, load_speakers
from .status import now_iso, write_json_atomic

PROJECT_SUMMARIES_CAP = 120_000   # characters of summaries in a project-scope prompt
HISTORY_TURNS = 20                # earlier turns carried into the prompt
TIMEOUT = 900

RULES = """Rules:
- Answer in the language of the question. Be concise unless the question asks for detail.
- Use only the material below{read_hint}. If it does not say, say so plainly; never invent.
- Cite the moment you rely on as {cite}."""


def chat_file(meeting: Path | None, project: Path | None) -> Path:
    return meeting / "work" / "chat.json" if meeting else project / "chat.json"


def load_chat(path: Path) -> list[dict]:
    try:
        return json.loads(path.read_text(encoding="utf-8")) if path.exists() else []
    except (OSError, ValueError):
        return []


def _history(turns: list[dict]) -> str:
    lines = [f"{'User' if t['role'] == 'user' else 'Assistant'}: {t['text']}" for t in turns[-HISTORY_TURNS:]]
    return "\n\n".join(lines) or "(none)"


def _read(path: Path) -> str:
    return path.read_text(encoding="utf-8") if path.exists() else "(missing)"


def _title(d: Path) -> str:
    try:
        m = load_meeting(d)
        return f"{m.startedAt[:10]} · {m.display_title}"
    except (ContractError, OSError):
        return d.name


STATUS_TITLES = {"todo": "TODO (not worked through yet)", "doing": "IN PROGRESS", "done": "DONE (worked through)"}


def owner_notes(d: Path) -> str:
    """The owner's board status and comments from the app's `notes.json`; empty when there is none."""
    try:
        data = json.loads((d / "notes.json").read_text(encoding="utf-8"))
    except (OSError, ValueError):
        return ""
    if not isinstance(data, dict):
        return ""
    lines = [f"Status: {STATUS_TITLES.get(data.get('status'), 'TODO (not worked through yet)')}"]
    done = [t for t in data.get("doneTasks") or [] if isinstance(t, str) and t.strip()]
    if done:
        lines.append("Tasks already done (checked off by the owner): " + "; ".join(done))
    for e in data.get("entries") or []:
        if isinstance(e, dict) and isinstance(e.get("text"), str) and e["text"].strip():
            lines.append(f"- {str(e.get('at', ''))[:16].replace('T', ' ')}: {e['text'].strip()}")
    return "\n".join(lines)


def call_prompt(d: Path, question: str, history: list[dict]) -> str:
    m = load_meeting(d)
    try:
        people = ", ".join(f"{s.name or s.id}{f' ({s.role})' if s.role else ''}"
                           for s in load_speakers(d).speakers if not s.unknown)
    except (ContractError, OSError):
        people = "(unknown)"
    return "\n\n".join([
        "You answer questions about one recorded work call.",
        RULES.format(read_hint="", cite="[mm:ss]"),
        f"Call: {m.project} · {m.startedAt[:10]} · {m.display_title}\nParticipants: {people}"
        + (f"\nOwner's note: {m.description}" if m.description else ""),
        *([f"## Owner's status and notes\n\n{notes}"] if (notes := owner_notes(d)) else []),
        "## Summary\n\n" + _read(d / "summary.md"),
        "## Transcript\n\n" + _read(d / "transcript-clean.md"),
        "## Conversation so far\n\n" + _history(history),
        "## Question\n\n" + question.strip(),
    ])


def project_prompt(project: Path, question: str, history: list[dict]) -> str:
    calls = sorted((c for c in project.iterdir() if (c / "summary.md").exists()), key=lambda c: c.name, reverse=True)
    parts, used, dropped = [], 0, []
    for c in calls:
        text = (c / "summary.md").read_text(encoding="utf-8")
        if used + len(text) > PROJECT_SUMMARIES_CAP and parts:
            dropped.append(c.name)
            continue
        used += len(text)
        notes = owner_notes(c)
        parts.append(f"### {_title(c)}\nFolder: `{c.name}/` (full transcript: `{c.name}/transcript-clean.md`)\n"
                     + (f"{notes}\n" if notes else "") + f"\n{text}")
    people = load_people(project.parent)
    directory = "\n".join(f"- {t.name}{f' ({t.role})' if t.role else ''}" for t in people) or "(empty)"
    note = f"\n\nOlder calls not included (open their files if needed): {', '.join(dropped)}" if dropped else ""
    return "\n\n".join([
        f"You answer questions about all recorded calls of the project «{project.name}», newest first.",
        RULES.format(read_hint=" and the call files in the current folder: open a full transcript when a summary "
                     "is not enough", cite="[YYYY-MM-DD · mm:ss]"),
        "People:\n" + directory,
        "## Calls\n\n" + ("\n\n".join(parts) or "(no processed calls yet)") + note,
        "## Conversation so far\n\n" + _history(history),
        "## Question\n\n" + question.strip(),
    ])


class AskError(Exception):
    def __init__(self, message: str, retryable: bool):
        super().__init__(message)
        self.retryable = retryable


_child: subprocess.Popen | None = None   # the running claude/codex, killed on SIGTERM («Зупинити» in the app)


def _kill(p: subprocess.Popen) -> None:
    """Kills the CLI and everything it started (its own process group)."""
    if p.poll() is None:
        try:
            os.killpg(p.pid, signal.SIGKILL)
        except (ProcessLookupError, PermissionError):   # already gone (macOS answers EPERM for a dead group)
            pass


def _on_term(signum, frame):
    if _child is not None:
        _kill(_child)
    sys.exit(128 + signum)


def _spawn(argv: list[str], cwd: Path, env: dict | None, prompt: str, err) -> subprocess.Popen:
    """Starts the CLI with the prompt on stdin; stderr goes to a file so a chatty child never blocks on a pipe."""
    global _child
    try:
        p = subprocess.Popen(argv, cwd=cwd, env=env, stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=err,
                             text=True, start_new_session=True)
    except FileNotFoundError as e:
        raise AskError(f"{Path(argv[0]).name} не знайдено", False) from e
    _child = p
    try:
        p.stdin.write(prompt)
        p.stdin.close()
    except BrokenPipeError:
        pass   # the child exited early; its exit code and stderr tell why
    return p


def _tail(err) -> str:
    err.seek(0)
    lines = [ln.strip() for ln in err.read().splitlines() if ln.strip()]
    return redact(lines[-1])[:200] if lines else ""


def run_claude(prompt: str, cwd: Path, read_files: bool, out=sys.stdout) -> str:
    """Streams text deltas to `out`; returns the full answer. Read is the only tool, and only in project scope."""
    path = claude.claude_cli_path()
    if not path:
        raise AskError("claude CLI не знайдено: встанови Claude Code (https://claude.com/claude-code) і увійди", False)
    argv = [path, "-p", "--setting-sources", "project", "--tools", "Read" if read_files else "",
            "--no-session-persistence", "--output-format", "stream-json", "--include-partial-messages", "--verbose"]
    env = {k: v for k, v in os.environ.items() if k not in ("ANTHROPIC_API_KEY", "ANTHROPIC_AUTH_TOKEN")}
    streamed, result, is_err, status = [], None, False, None
    with tempfile.TemporaryFile("w+") as err:
        p = _spawn(argv, cwd, env, prompt, err)
        watchdog = threading.Timer(TIMEOUT, _kill, (p,))   # a hung CLI never blocks the stream loop forever
        watchdog.start()
        try:
            for line in p.stdout:
                try:
                    e = json.loads(line)
                except ValueError:
                    continue
                if e.get("type") == "stream_event":
                    delta = (e.get("event") or {}).get("delta") or {}
                    if delta.get("type") == "text_delta":
                        streamed.append(delta["text"])
                        out.write(delta["text"])
                        out.flush()
                elif e.get("type") == "result":
                    is_err, status, result = bool(e.get("is_error")), e.get("api_error_status"), e.get("result")
            p.wait()
        finally:
            timed_out = not watchdog.is_alive() and p.returncode is not None and p.returncode < 0
            watchdog.cancel()
            if p.poll() is None:
                _kill(p)
                p.wait()
        if timed_out:
            raise AskError(f"claude -p: немає відповіді за {TIMEOUT // 60} хв", True)
        if is_err or p.returncode != 0:
            detail = str(result)[:200] if is_err and result else _tail(err) or f"код {p.returncode}"
            retryable = status is None and not is_err or status == 429 or (status or 0) >= 500
            raise AskError(f"claude -p: {redact(detail)}", retryable=retryable)
    return result if result is not None else "".join(streamed)


def run_codex(prompt: str, cwd: Path, out=sys.stdout) -> str:
    """Codex in a read-only sandbox; prints the final answer when it completes."""
    path = next((p for p in [os.environ.get("EARSHOT_CODEX"), "/opt/homebrew/bin/codex", "/usr/local/bin/codex"]
                 if p and Path(p).exists()), None) or "codex"
    with tempfile.TemporaryDirectory(prefix="earshot-codex-") as tmp, tempfile.TemporaryFile("w+") as err:
        last = Path(tmp) / "last.txt"
        try:
            p = _spawn([path, "exec", "--sandbox", "read-only", "--skip-git-repo-check", "--ephemeral",
                        "-C", str(cwd), "--output-last-message", str(last), "-"], cwd, None, prompt, err)
        except AskError as e:
            raise AskError("codex CLI не знайдено: встанови Codex (`brew install codex`) і увійди", False) from e
        try:
            p.wait(timeout=TIMEOUT)
        except subprocess.TimeoutExpired as e:
            _kill(p)
            p.wait()
            raise AskError("codex: немає відповіді за 15 хв", True) from e
        if p.returncode != 0 or not last.exists():
            raise AskError(f"codex exec: {_tail(err) or f'код {p.returncode}'}", retryable=True)
        answer = last.read_text(encoding="utf-8").strip()
    out.write(answer)
    out.flush()
    return answer


def ask(question: str, meeting: Path | None, project: Path | None, provider: str, out=sys.stdout) -> str:
    path = chat_file(meeting, project)
    history = load_chat(path)
    if meeting:
        prompt, cwd, read_files = call_prompt(meeting, question, history), meeting, False
    else:
        prompt, cwd, read_files = project_prompt(project, question, history), project, True
    answer = run_codex(prompt, cwd, out) if provider == "codex" else run_claude(prompt, cwd, read_files, out)
    path.parent.mkdir(parents=True, exist_ok=True)
    turns = history + [{"role": "user", "text": question.strip(), "at": now_iso()},
                       {"role": "assistant", "text": answer, "at": now_iso(), "provider": provider}]
    write_json_atomic(path, turns)
    usage.record((meeting / "work") if meeting else project, {"kind": "chat", "provider": provider,
                                                               "model": provider, "usd": 0.0})
    return answer


def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser(prog="earshot-ask", description=__doc__)
    scope = ap.add_mutually_exclusive_group(required=True)
    scope.add_argument("--meeting", type=Path)
    scope.add_argument("--project", type=Path)
    ap.add_argument("--provider", choices=["claude", "codex"], default=os.environ.get("EARSHOT_CHAT", "claude"))
    args = ap.parse_args(argv)
    signal.signal(signal.SIGTERM, _on_term)
    question = sys.stdin.read()
    if not question.strip():
        print("порожнє питання", file=sys.stderr)
        return 1
    try:
        ask(question, args.meeting, args.project, args.provider)
    except AskError as e:
        print(str(e), file=sys.stderr)
        return 75 if e.retryable else 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
