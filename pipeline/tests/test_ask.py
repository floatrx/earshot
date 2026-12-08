import io
import json
import stat

import pytest

from earshot import ask, claude


@pytest.fixture
def call(meeting_dir):
    (meeting_dir / "summary.md").write_text("# Зустріч «Реліз»\n\nTL;DR: релізимо в пʼятницю.\n", encoding="utf-8")
    (meeting_dir / "transcript-clean.md").write_text("**[00:10] Тарас:** Релізимо в пʼятницю.\n", encoding="utf-8")
    return meeting_dir


def fake_claude(tmp_path, events, exit_code=0):
    """A stand-in `claude` that prints stream-json events and records its argv and stdin."""
    script = tmp_path / "claude"
    lines = "\n".join(json.dumps(e, ensure_ascii=False) for e in events)
    script.write_text(f"#!/bin/sh\necho \"$@\" > {tmp_path}/argv\ncat > {tmp_path}/stdin\ncat <<'EOF'\n{lines}\nEOF\n"
                      f"exit {exit_code}\n", encoding="utf-8")
    script.chmod(script.stat().st_mode | stat.S_IEXEC)
    return script


def delta(text):
    return {"type": "stream_event", "event": {"type": "content_block_delta", "delta": {"type": "text_delta", "text": text}}}


def test_call_prompt_has_summary_transcript_history_and_question(call):
    p = ask.call_prompt(call, "Коли реліз?", [{"role": "user", "text": "Привіт"}, {"role": "assistant", "text": "Вітаю"}])
    assert "TL;DR: релізимо" in p and "[00:10] Тарас" in p
    assert "User: Привіт\n\nAssistant: Вітаю" in p
    assert p.rstrip().endswith("Коли реліз?") and "[mm:ss]" in p


def test_project_prompt_lists_calls_newest_first_and_caps(call, monkeypatch):
    other = call.parent / "2026-12-01 1000 Zoom"
    other.mkdir()
    (other / "summary.md").write_text("старий дзвінок", encoding="utf-8")
    p = ask.project_prompt(call.parent, "Що зависло?", [])
    assert p.index("релізимо") < p.index("старий дзвінок")
    assert "`2026-12-01 1000 Zoom/transcript-clean.md`" in p and "[YYYY-MM-DD · mm:ss]" in p
    monkeypatch.setattr(ask, "PROJECT_SUMMARIES_CAP", 10)
    assert "Older calls not included" in ask.project_prompt(call.parent, "?", [])


def test_streams_and_saves_both_turns(call, tmp_path, monkeypatch):
    monkeypatch.setattr(claude, "claude_cli_path", lambda: str(fake_claude(tmp_path, [
        delta("У пʼят"), delta("ницю [00:10]."), {"type": "result", "is_error": False, "result": "У пʼятницю [00:10]."}])))
    out = io.StringIO()
    assert ask.ask("Коли реліз?", call, None, "claude", out) == "У пʼятницю [00:10]."
    assert out.getvalue() == "У пʼятницю [00:10]."
    argv = (tmp_path / "argv").read_text()
    assert "--tools  --no-session-persistence" in argv and "stream-json" in argv   # no tools in call scope
    chat = json.loads((call / "work" / "chat.json").read_text())
    assert [t["role"] for t in chat] == ["user", "assistant"] and chat[1]["provider"] == "claude"
    ask.ask("А хто?", call, None, "claude", io.StringIO())
    assert "User: Коли реліз?" in (tmp_path / "stdin").read_text()             # history goes back in


def test_project_scope_allows_only_read(call, tmp_path, monkeypatch):
    monkeypatch.setattr(claude, "claude_cli_path", lambda: str(fake_claude(tmp_path, [
        {"type": "result", "is_error": False, "result": "ok"}])))
    ask.ask("?", None, call.parent, "claude", io.StringIO())
    assert "--tools Read --no-session-persistence" in (tmp_path / "argv").read_text()
    assert (call.parent / "chat.json").exists()


def test_errors_map_to_exit_codes(call, tmp_path, monkeypatch, capsys):
    monkeypatch.setattr(claude, "claude_cli_path", lambda: None)
    monkeypatch.setattr("sys.stdin", io.StringIO("Коли?"))
    assert ask.main(["--meeting", str(call)]) == 1
    assert "claude CLI не знайдено" in capsys.readouterr().err
    monkeypatch.setattr(claude, "claude_cli_path", lambda: str(fake_claude(tmp_path, [
        {"type": "result", "is_error": True, "api_error_status": 529}], exit_code=1)))
    monkeypatch.setattr("sys.stdin", io.StringIO("Коли?"))
    assert ask.main(["--meeting", str(call)]) == 75
    assert not (call / "work" / "chat.json").exists()                           # a failed turn is not saved
