"""Run `claude -p` headless: no user settings (so no user hooks fire), no tools, no saved session."""
from __future__ import annotations

import json
import os
import shutil
import subprocess
from pathlib import Path

from .errors import LLMError

TIMEOUT = 1800


def claude_cli_path() -> str | None:
    found = shutil.which("claude")
    if found:
        return found
    for p in ("/opt/homebrew/bin/claude", str(Path.home() / ".local/bin/claude"), "/usr/local/bin/claude"):
        if Path(p).exists():
            return p
    return None


def argv_for(schema: dict | None, model: str | None) -> list[str]:
    argv = [claude_cli_path() or "claude", "-p", "--setting-sources", "project", "--tools", "",
            "--no-session-persistence", "--output-format", "json"]
    if schema is not None:
        argv += ["--json-schema", json.dumps(schema, ensure_ascii=False)]
    if model:
        argv += ["--model", model]
    return argv


def run(prompt: str, cwd: Path, schema: dict | None = None, model: str | None = None) -> str | dict:
    # An API key in the env would switch the CLI from the subscription to API billing.
    env = {k: v for k, v in os.environ.items() if k not in ("ANTHROPIC_API_KEY", "ANTHROPIC_AUTH_TOKEN")}
    try:
        p = subprocess.run(argv_for(schema, model), input=prompt, cwd=cwd, env=env, capture_output=True,
                           text=True, timeout=TIMEOUT)
    except subprocess.TimeoutExpired as e:
        raise LLMError(f"claude -p timed out after {TIMEOUT}s", retryable=True) from e
    except FileNotFoundError as e:
        raise LLMError("claude CLI not found", retryable=False) from e
    try:
        out = json.loads(p.stdout)
    except json.JSONDecodeError:
        raise LLMError(f"claude -p exit {p.returncode}: {(p.stderr or p.stdout).strip()[-300:]}", retryable=True)
    if p.returncode != 0 or out.get("is_error"):
        status = out.get("api_error_status")
        retryable = status is None or status == 429 or status >= 500
        raise LLMError(f"claude -p error ({status}): {str(out.get('result'))[:300]}", retryable=retryable)
    if schema is not None:
        data = out.get("structured_output")
        if not isinstance(data, dict):
            raise LLMError("claude -p returned no structured output", retryable=False, schema_violation=True)
        return data
    return out.get("result") or ""
