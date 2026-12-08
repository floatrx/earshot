"""earshot-ask: answer a question about one call or a whole project with `claude -p` or `codex exec`.

The question comes on stdin. The answer streams to stdout as it arrives, and both turns are appended to the
chat file when it completes. Exit codes: 0 done, 75 retryable, 1 failed (message on stderr).
"""
from __future__ import annotations

import argparse
import json
import os
import subprocess
import sys
import tempfile
from pathlib import Path

from . import claude, usage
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
        parts.append(f"### {_title(c)}\nFolder: `{c.name}/` (full transcript: `{c.name}/transcript-clean.md`)\n\n{text}")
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


def run_claude(prompt: str, cwd: Path, read_files: bool, out=sys.stdout) -> str:
    """Streams text deltas to `out`; returns the full answer. Read is the only tool, and only in project scope."""
    path = claude.claude_cli_path()
    if not path:
        raise AskError("claude CLI не знайдено: встанови Claude Code (https://claude.com/claude-code) і увійди", False)
    argv = [path, "-p", "--setting-sources", "project", "--tools", "Read" if read_files else "",
            "--no-session-persistence", "--output-format", "stream-json", "--include-partial-messages", "--verbose"]
    env = {k: v for k, v in os.environ.items() if k not in ("ANTHROPIC_API_KEY", "ANTHROPIC_AUTH_TOKEN")}
    p = subprocess.Popen(argv, cwd=cwd, env=env, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                         stderr=subprocess.PIPE, text=True)
    p.stdin.write(prompt)
    p.stdin.close()
    streamed, result, error = [], None, None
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
            if e.get("is_error"):
                error = e.get("api_error_status")
            result = e.get("result")
    p.wait(timeout=TIMEOUT)
    if p.returncode != 0 or error is not None:
        raise AskError(f"claude -p: помилка ({error or p.returncode})", retryable=error in (None, 429) or (error or 0) >= 500)
    return result if result is not None else "".join(streamed)


def run_codex(prompt: str, cwd: Path, out=sys.stdout) -> str:
    """Codex in a read-only sandbox; prints the final answer when it completes."""
    path = next((p for p in [os.environ.get("EARSHOT_CODEX"), "/opt/homebrew/bin/codex", "/usr/local/bin/codex"]
                 if p and Path(p).exists()), None) or "codex"
    with tempfile.TemporaryDirectory(prefix="earshot-codex-") as tmp:
        last = Path(tmp) / "last.txt"
        try:
            p = subprocess.run([path, "exec", "--sandbox", "read-only", "--skip-git-repo-check", "--ephemeral",
                                "-C", str(cwd), "--output-last-message", str(last), "-"],
                               input=prompt, capture_output=True, text=True, timeout=TIMEOUT)
        except FileNotFoundError as e:
            raise AskError("codex CLI не знайдено: встанови Codex (`brew install codex`) і увійди", False) from e
        except subprocess.TimeoutExpired as e:
            raise AskError("codex: час вийшов", True) from e
        if p.returncode != 0 or not last.exists():
            raise AskError(f"codex exec: помилка (exit {p.returncode})", retryable=True)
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
