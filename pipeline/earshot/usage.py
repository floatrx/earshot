"""What a meeting cost: every paid API call appends one entry to work/usage.json (an estimate, for the app)."""
from __future__ import annotations

import json
import os
from pathlib import Path

from .status import now_iso

# USD, from https://developers.openai.com/api/docs/pricing (2026-12-08). Anthropic API prices are not
# tracked here: its entries keep the tokens and leave usd empty. claude-cli runs on the subscription.
TRANSCRIBE_PER_MINUTE = 0.006
OPENAI_PER_MTOK = {"gpt-4.1": (2.00, 8.00)}


def _file(work: Path) -> Path:
    return Path(work) / "usage.json"


def load(work: Path) -> list[dict]:
    f = _file(work)
    try:
        data = json.loads(f.read_text(encoding="utf-8")) if f.exists() else []
    except (OSError, ValueError):
        return []
    return data if isinstance(data, list) else []


def record(work: Path, entry: dict) -> None:
    """Appends one entry, atomically; never fails the step that paid for the call."""
    try:
        work = Path(work)
        work.mkdir(parents=True, exist_ok=True)
        entries = load(work) + [{"at": now_iso(), **entry}]
        tmp = _file(work).with_suffix(".json.tmp")
        tmp.write_text(json.dumps(entries, ensure_ascii=False, indent=1) + "\n", encoding="utf-8")
        os.replace(tmp, _file(work))
    except Exception:   # cost bookkeeping must never fail a step that already paid for the call
        pass


def transcription(work: Path, model: str, seconds: float) -> None:
    record(work, {"kind": "transcribe", "provider": "openai", "model": model, "seconds": round(seconds, 1),
                  "usd": round(seconds / 60 * TRANSCRIBE_PER_MINUTE, 4)})


def llm(work: Path, provider: str, model: str, input_tokens: int, output_tokens: int,
        usd: float | None = None) -> None:
    if usd is None and provider == "openai" and model in OPENAI_PER_MTOK:
        pin, pout = OPENAI_PER_MTOK[model]
        usd = (input_tokens * pin + output_tokens * pout) / 1_000_000
    record(work, {"kind": "llm", "provider": provider, "model": model, "input_tokens": input_tokens,
                  "output_tokens": output_tokens, "usd": None if usd is None else round(usd, 4)})
