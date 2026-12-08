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
    """(bot token, chat id), or None when Telegram is not configured (the step is then skipped).

    Environment first, then ~/.config/secrets/earshot-telegram.env with EARSHOT_TELEGRAM_TOKEN and
    EARSHOT_TELEGRAM_CHAT_ID. The token may instead stay in a bot's own env file, named by
    EARSHOT_TELEGRAM_TOKEN_FILE (a KEY=VALUE file; the key is EARSHOT_TELEGRAM_TOKEN_KEY, default TG_BOT_TOKEN).
    """
    conf = read_env_file(_home() / ".config/secrets/earshot-telegram.env")
    get = lambda k: os.environ.get(k) or conf.get(k)
    token = get("EARSHOT_TELEGRAM_TOKEN")
    if not token and get("EARSHOT_TELEGRAM_TOKEN_FILE"):
        path = Path(get("EARSHOT_TELEGRAM_TOKEN_FILE")).expanduser()
        token = read_env_file(path).get(get("EARSHOT_TELEGRAM_TOKEN_KEY") or "TG_BOT_TOKEN")
    chat = get("EARSHOT_TELEGRAM_CHAT_ID")
    return (token, chat) if token and chat else None
