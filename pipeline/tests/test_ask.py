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


def test_owner_notes_go_into_call_and_project_prompts(call):
    assert "Owner's status" not in ask.call_prompt(call, "?", [])   # no notes.json: no section
    (call / "notes.json").write_text(json.dumps({"version": 1, "status": "doing", "entries": [
        {"id": "a", "at": "2026-12-09T10:14:00+02:00", "from": "todo", "to": "doing"},
        {"id": "b", "at": "2026-12-09T12:02:00+02:00", "text": "чекаю дизайн"},
    ]}, ensure_ascii=False), encoding="utf-8")
    p = ask.call_prompt(call, "?", [])
    assert "## Owner's status and notes\n\nStatus: IN PROGRESS\n- 2026-12-09 12:02: чекаю дизайн" in p
    assert "todo" not in p.split("## Summary")[0].lower().split("status:")[1].split("\n")[0]
    assert "Status: IN PROGRESS" in ask.project_prompt(call.parent, "?", [])


def test_broken_notes_file_is_ignored(call):
    (call / "notes.json").write_text("{ broken", encoding="utf-8")
    assert "Owner's status" not in ask.call_prompt(call, "?", [])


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


def test_error_result_without_status_is_not_saved_as_an_answer(call, tmp_path, monkeypatch):
    """A not-logged-in CLI reports is_error with no api_error_status, sometimes with exit 0."""
    monkeypatch.setattr(claude, "claude_cli_path", lambda: str(fake_claude(tmp_path, [
        {"type": "result", "is_error": True, "api_error_status": None, "result": "Not logged in · Please run /login"}])))
    with pytest.raises(ask.AskError) as e:
        ask.ask("?", call, None, "claude", io.StringIO())
    assert "Not logged in" in str(e.value) and not e.value.retryable
    assert not (call / "work" / "chat.json").exists()


def test_a_hung_cli_times_out_and_is_killed(call, tmp_path, monkeypatch):
    script = tmp_path / "claude"
    script.write_text("#!/bin/sh\ncat > /dev/null\nsleep 30\n", encoding="utf-8")
    script.chmod(0o755)
    monkeypatch.setattr(claude, "claude_cli_path", lambda: str(script))
    monkeypatch.setattr(ask, "TIMEOUT", 1)
    with pytest.raises(ask.AskError) as e:
        ask.ask("?", call, None, "claude", io.StringIO())
    assert e.value.retryable and "немає відповіді" in str(e.value)


def test_a_cli_that_exits_before_reading_the_prompt_is_a_clean_error(call, tmp_path, monkeypatch):
    script = tmp_path / "claude"
    script.write_text("#!/bin/sh\necho 'boom: config broken' >&2\nexit 2\n", encoding="utf-8")
    script.chmod(0o755)
    monkeypatch.setattr(claude, "claude_cli_path", lambda: str(script))
    monkeypatch.setattr(ask, "call_prompt", lambda *a: "x" * 2_000_000)   # far bigger than a pipe buffer
    with pytest.raises(ask.AskError) as e:
        ask.ask("?", call, None, "claude", io.StringIO())
    assert "boom: config broken" in str(e.value)


def test_done_tasks_reach_the_prompt(call):
    (call / "notes.json").write_text(json.dumps({"version": 1, "status": "doing", "entries": [],
                                                 "doneTasks": ["Сховати Apple Pay за фіча-флагом"]},
                                                ensure_ascii=False), encoding="utf-8")
    assert "Tasks already done (checked off by the owner): Сховати Apple Pay за фіча-флагом" in ask.call_prompt(call, "?", [])
