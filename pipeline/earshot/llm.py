"""One entry point for the text steps; the provider comes from EARSHOT_LLM (set by the app)."""
from __future__ import annotations

import json
import os
from pathlib import Path

from . import claude, secrets, usage
from .errors import LLMError

PROVIDERS = ("claude-cli", "anthropic", "openai")
ANTHROPIC_MODELS = {"smart": "claude-opus-5-5", "fast": "claude-sonnet-5-5"}
CLAUDE_CLI_MODELS = {"smart": None, "fast": "sonnet"}
MAX_TOKENS = 64000

__all__ = ["LLMError", "run", "default_provider", "claude_cli_path"]


def claude_cli_path() -> str | None:
    return claude.claude_cli_path()


def default_provider() -> str:
    if claude_cli_path():
        return "claude-cli"
    if secrets.anthropic_key_or_none():
        return "anthropic"
    return "openai"


def run(prompt: str, cwd: Path, schema: dict | None = None, tier: str = "smart") -> str | dict:
    """Run one prompt. `tier` is "smart" (summary, naming) or "fast" (cleanup).
    A schema violation is retried once, then raised as non-retryable."""
    provider = os.environ.get("EARSHOT_LLM") or default_provider()
    impl = {"claude-cli": _claude_cli, "anthropic": _anthropic, "openai": _openai}.get(provider)
    if impl is None:
        raise LLMError(f"unknown EARSHOT_LLM={provider!r}; expected one of {PROVIDERS}", retryable=False)
    try:
        return impl(prompt, cwd, schema, tier)
    except LLMError as e:
        if not e.schema_violation:
            raise
        return impl(prompt, cwd, schema, tier)


def _parse(text: str, schema: dict | None) -> str | dict:
    if schema is None:
        return text
    try:
        data = json.loads(text)
    except json.JSONDecodeError as e:
        raise LLMError("model returned invalid JSON", retryable=False, schema_violation=True) from e
    if not isinstance(data, dict):
        raise LLMError("model returned non-object JSON", retryable=False, schema_violation=True)
    return data


def _claude_cli(prompt: str, cwd: Path, schema: dict | None, tier: str) -> str | dict:
    # The subscription pays: recorded with usd 0, the tokens are not reported by `claude -p` reliably.
    result = claude.run(prompt, cwd, schema=schema, model=CLAUDE_CLI_MODELS[tier])
    usage.llm(cwd, "claude-cli", CLAUDE_CLI_MODELS[tier] or "default", 0, 0, usd=0.0)
    return result


def _anthropic(prompt: str, cwd: Path, schema: dict | None, tier: str) -> str | dict:
    import anthropic

    key = secrets.anthropic_key_or_none()
    if not key:
        raise LLMError("Anthropic API key is not set (Settings → Ключі)", retryable=False)
    client = anthropic.Anthropic(api_key=key, max_retries=3)
    kw: dict = {
        "model": ANTHROPIC_MODELS[tier], "max_tokens": MAX_TOKENS,
        "betas": ["server-side-fallback-2026-07-01"], "fallbacks": "default",
        "messages": [{"role": "user", "content": prompt}],
    }
    if schema is not None:
        kw["output_config"] = {"format": {"type": "json_schema", "schema": schema}}
    try:
        with client.beta.messages.stream(**kw) as stream:
            msg = stream.get_final_message()
    except (anthropic.RateLimitError, anthropic.APIConnectionError, anthropic.InternalServerError) as e:
        raise LLMError(f"Anthropic API: {type(e).__name__}", retryable=True) from e
    except anthropic.APIStatusError as e:
        raise LLMError(f"Anthropic API {e.status_code}: {e.message}", retryable=e.status_code >= 500) from e
    u = getattr(msg, "usage", None)
    usage.llm(cwd, "anthropic", ANTHROPIC_MODELS[tier], getattr(u, "input_tokens", 0) or 0,
              getattr(u, "output_tokens", 0) or 0)
    if msg.stop_reason == "refusal":
        raise LLMError("Anthropic API refused the request", retryable=False)
    if msg.stop_reason == "max_tokens":
        raise LLMError("Anthropic API hit max_tokens", retryable=False)
    return _parse("".join(b.text for b in msg.content if b.type == "text"), schema)


def _openai(prompt: str, cwd: Path, schema: dict | None, tier: str) -> str | dict:
    import openai

    client = openai.OpenAI(api_key=secrets.openai_key(), max_retries=3)
    kw: dict = {"model": os.environ.get("EARSHOT_OPENAI_MODEL", "gpt-4.1"),
                "messages": [{"role": "user", "content": prompt}]}
    if schema is not None:
        kw["response_format"] = {"type": "json_schema",
                                 "json_schema": {"name": "result", "schema": schema, "strict": True}}
    try:
        r = client.chat.completions.create(**kw)
    except (openai.RateLimitError, openai.APIConnectionError, openai.InternalServerError) as e:
        raise LLMError(f"OpenAI API: {type(e).__name__}", retryable=True) from e
    except openai.APIStatusError as e:
        raise LLMError(f"OpenAI API {e.status_code}", retryable=e.status_code >= 500) from e
    u = getattr(r, "usage", None)
    usage.llm(cwd, "openai", kw["model"], getattr(u, "prompt_tokens", 0) or 0, getattr(u, "completion_tokens", 0) or 0)
    return _parse(r.choices[0].message.content or "", schema)
