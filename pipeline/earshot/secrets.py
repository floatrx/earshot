"""Secrets: read from the environment first, then from env files. Never print a value."""
from __future__ import annotations

import os
import re
from pathlib import Path

_REDACTIONS = [
    (re.compile(r"bot\d+:[\w-]+"), "bot<REDACTED>"),
    (re.compile(r"sk-[\w-]+"), "sk-<REDACTED>"),
]


class SecretMissing(RuntimeError):
    """A required secret is not configured. The message names the setting, never a value."""


def redact(s: str) -> str:
    for pattern, repl in _REDACTIONS:
        s = pattern.sub(repl, s)
    return s


def _home() -> Path:
    return Path(os.environ.get("HOME", str(Path.home())))


def read_env_file(path: Path) -> dict[str, str]:
    """Parse KEY=VALUE lines; tolerates comments, blank lines, `export ` and quotes."""
    out: dict[str, str] = {}
    if not path.is_file():
        return out
    for line in path.read_text(encoding="utf-8").splitlines():
        line = line.strip()
        if not line or line.startswith("#") or "=" not in line:
            continue
        if line.startswith("export "):
            line = line[len("export "):]
        key, value = line.split("=", 1)
        out[key.strip()] = value.strip().strip("'\"")
    return out


def _key(var: str, filename: str) -> str | None:
    value = os.environ.get(var) or read_env_file(_home() / ".config/secrets" / filename).get(var)
    return value or None


def openai_key() -> str:
    key = _key("OPENAI_API_KEY", "openai.env")
    if not key:
        raise SecretMissing("OpenAI API key is not set (Settings → Ключі, or ~/.config/secrets/openai.env)")
    return key


def anthropic_key_or_none() -> str | None:
    return _key("ANTHROPIC_API_KEY", "anthropic.env")


def telegram() -> tuple[str, str] | None:
    """(bot token, chat id) for the owner's machine, or None when Telegram is not configured."""
    token = read_env_file(_home() / ".config/secrets/claude-mate-bot.env").get("TG_CLAUDE_BOT_TOKEN")
    chat = read_env_file(_home() / "Projects/Floatrx/claude-bot/.env").get("OWNER_CHAT_ID")
    return (token, chat) if token and chat else None
