import json
import shutil
import subprocess

import pytest

from conftest import FIXTURES, write_json
from earshot import claude, llm, steps_text
from earshot.contracts import load_speakers, save_speakers
from earshot.merge import speakers_of
from earshot.transcribe import Segment, load_segments, save_segments


def S(start, end, sp, text="t", src="system"):
    return Segment(start, end, sp, text, src)


@pytest.fixture
def meeting(meeting_dir):
    """A merged meeting: segments, draft speakers.json, transcript-raw.md, and a project roster."""
    shutil.copy(FIXTURES / "project.json", meeting_dir.parent / "project.json")
    segs = [S(0, 5, "ME", "привіт", "mic"), S(6, 12, "S1", "Тарас тут"), S(13, 20, "S2", "я дизайнер"),
            S(21, 27, "S3", "і ще я")]
    (meeting_dir / "work").mkdir()
    save_segments(meeting_dir / "work/segments.json", segs)
    save_speakers(meeting_dir, speakers_of(segs, "Андрій"))
    steps_text.write_raw_from_segments(meeting_dir)
    return meeting_dir


@pytest.fixture
def fake_llm(monkeypatch):
    calls = []

    def run(prompt, cwd, schema=None, tier="smart"):
        calls.append({"prompt": prompt, "schema": schema, "tier": tier})
        return fake_llm.reply(prompt, schema) if callable(fake_llm.reply) else fake_llm.reply

    monkeypatch.setattr(llm, "run", run)
    fake_llm.calls = calls
    return fake_llm


def test_name_never_overwrites_confirmed(meeting, fake_llm):
    sp = load_speakers(meeting)
    s1 = sp.by_id()["S1"]
    s1.name, s1.role, s1.confirmed = "Тарас", "PM", True
    save_speakers(meeting, sp)
    fake_llm.reply = {"speakers": [
        {"id": "S1", "name": "Хтось", "role": "QA", "confidence": 0.9, "mergeInto": None},
        {"id": "S2", "name": "Оля", "role": "Дизайнер", "confidence": 0.8, "mergeInto": None},
        {"id": "S3", "name": None, "role": "Шеф", "confidence": 0.2, "mergeInto": None}]}
    steps_text.name(meeting)
    got = load_speakers(meeting).by_id()
    assert (got["S1"].name, got["S1"].role, got["S1"].confirmed) == ("Тарас", "PM", True)
    assert (got["S2"].name, got["S2"].role, got["S2"].confidence) == ("Оля", "Дизайнер", 0.8)
    assert got["S3"].role is None                       # not an allowed role
    assert "S1" not in fake_llm.calls[0]["prompt"].split("For every id in this list:")[1].split("\n")[0]
    assert "Тарас (PM)" in fake_llm.calls[0]["prompt"]   # roster reaches the prompt


def test_name_merge_into_rewrites_segments(meeting, fake_llm):
    fake_llm.reply = {"speakers": [
        {"id": "S1", "name": "Тарас", "role": "PM", "confidence": 0.9, "mergeInto": None},
        {"id": "S2", "name": None, "role": None, "confidence": 0.1, "mergeInto": None},
        {"id": "S3", "name": "Тарас", "role": "PM", "confidence": 0.9, "mergeInto": "S1"}]}
    steps_text.name(meeting)
    segs = load_segments(meeting / "work/segments.json")
    assert [s.speaker for s in segs] == ["ME", "S1", "S2", "S1"]
    sp = load_speakers(meeting).by_id()
    assert "S3" not in sp and sp["S1"].talkSeconds == 12.0
    assert "S3" not in (meeting / "transcript-raw.md").read_text()


def test_unknown_speaker_rendered_as_spiker_letter(meeting):
    sp = load_speakers(meeting)
    by = sp.by_id()
    by["S1"].name, by["S1"].confidence = "Тарас", 0.9
    by["S3"].name, by["S3"].confidence = "Хтось", 0.4     # a weak guess still shows as unknown
    assert steps_text.label("S1", sp) == "Тарас"
    assert steps_text.label("S2", sp) == "Спікер B"
    assert steps_text.label("S3", sp) == "Спікер C"
    assert steps_text.label("ME", sp) == "Андрій"


def test_clean_slices_by_20_minutes_and_concatenates(meeting, fake_llm):
    segs = [S(10, 15, "ME", "a", "mic"), S(1300, 1305, "S1", "b"), S(1306, 1315, "S1", "c"),
            S(2500, 2505, "S2", "d")]
    save_segments(meeting / "work/segments.json", segs)
    fake_llm.reply = lambda prompt, schema: f"OUT{len(fake_llm.calls)}"
    steps_text.clean(meeting)
    assert len(fake_llm.calls) == 3 and all(c["tier"] == "fast" for c in fake_llm.calls)
    assert "**[00:10] Андрій:** a" in fake_llm.calls[0]["prompt"]
    assert "**[21:40] Спікер A:** b c" in fake_llm.calls[1]["prompt"]
    assert "**[41:40] Спікер B:** d" in fake_llm.calls[2]["prompt"]
    text = (meeting / "transcript-clean.md").read_text()
    assert text.index("OUT1") < text.index("OUT2") < text.index("OUT3")
    assert text.startswith("# Транскрипт")


def test_summary_warning_line_when_unknown(meeting, fake_llm):
    (meeting / "transcript-clean.md").write_text("# Транскрипт\n\n**[00:00] Андрій:** привіт\n")
    fake_llm.reply = "# Зустріч\n\nтекст\n"
    steps_text.summary(meeting)
    out = (meeting / "summary.md").read_text()
    assert out.startswith("> ⚠️ Учасники не розпізнані: 3\n\n# Зустріч")
    assert "Спікер A — невідомо" in fake_llm.calls[0]["prompt"]
    # All known → no warning.
    sp = load_speakers(meeting)
    for s in sp.speakers:
        s.confirmed = True
    save_speakers(meeting, sp)
    steps_text.summary(meeting)
    assert (meeting / "summary.md").read_text().startswith("# Зустріч")


def test_claude_invocation_flags(tmp_path, monkeypatch):
    seen = {}

    def fake_run(argv, **kw):
        seen["argv"], seen["kw"] = argv, kw
        out = {"type": "result", "is_error": False, "result": "{}", "structured_output": {"ok": True}}
        return subprocess.CompletedProcess(argv, 0, stdout=json.dumps(out), stderr="")

    monkeypatch.setattr(claude.subprocess, "run", fake_run)
    got = claude.run("PROMPT", tmp_path, schema={"type": "object"}, model="sonnet")
    argv = seen["argv"]
    assert got == {"ok": True}
    assert argv[argv.index("--setting-sources") + 1] == "project"
    assert argv[argv.index("--tools") + 1] == ""
    assert "--no-session-persistence" in argv and "--bare" not in argv
    assert argv[argv.index("--model") + 1] == "sonnet"
    assert seen["kw"]["input"] == "PROMPT" and seen["kw"]["cwd"] == tmp_path
    assert "PROMPT" not in argv                        # prompt goes on stdin


def test_claude_error_is_retryable_on_5xx(tmp_path, monkeypatch):
    out = {"type": "result", "is_error": True, "result": "API Error: 529 overloaded", "api_error_status": 529}
    monkeypatch.setattr(claude.subprocess, "run",
                        lambda argv, **kw: subprocess.CompletedProcess(argv, 1, stdout=json.dumps(out), stderr=""))
    with pytest.raises(llm.LLMError) as e:
        claude.run("p", tmp_path)
    assert e.value.retryable


def test_llm_provider_dispatch(tmp_path, monkeypatch):
    hits = []
    monkeypatch.setattr(llm, "_claude_cli", lambda *a: hits.append("claude-cli") or "x")
    monkeypatch.setattr(llm, "_anthropic", lambda *a: hits.append("anthropic") or "x")
    monkeypatch.setattr(llm, "_openai", lambda *a: hits.append("openai") or "x")
    for name in ("claude-cli", "anthropic", "openai"):
        monkeypatch.setenv("EARSHOT_LLM", name)
        llm.run("p", tmp_path)
    assert hits == ["claude-cli", "anthropic", "openai"]
    monkeypatch.setenv("EARSHOT_LLM", "bogus")
    with pytest.raises(llm.LLMError):
        llm.run("p", tmp_path)
    # Default: the CLI when it is installed, else Anthropic with a key, else OpenAI.
    monkeypatch.delenv("EARSHOT_LLM")
    monkeypatch.setattr(llm, "claude_cli_path", lambda: None)
    monkeypatch.setattr(llm.secrets, "anthropic_key_or_none", lambda: "k")
    assert llm.default_provider() == "anthropic"
    monkeypatch.setattr(llm.secrets, "anthropic_key_or_none", lambda: None)
    assert llm.default_provider() == "openai"


def test_summary_saves_topic_and_passes_the_owner_note(meeting, fake_llm):
    (meeting / "transcript-clean.md").write_text("# Транскрипт\n\n**[00:00] Андрій:** привіт\n")
    m = json.loads((meeting / "meeting.json").read_text())
    m["title"], m["description"] = "Мій заголовок", "синк з TL про аналітику"
    write_json(meeting / "meeting.json", m)
    fake_llm.reply = "# Зустріч «Паттерн сторінок аналітики + звіти» — вижимка й аналіз\n\nтекст\n"
    steps_text.summary(meeting)
    saved = json.loads((meeting / "meeting.json").read_text())
    assert saved["topic"] == "Паттерн сторінок аналітики + звіти"
    assert saved["title"] == "Мій заголовок"          # the user's fields survive
    assert "синк з TL про аналітику" in fake_llm.calls[0]["prompt"]


def test_no_owner_note_leaves_no_placeholder(meeting, fake_llm):
    (meeting / "transcript-clean.md").write_text("# Транскрипт\n")
    fake_llm.reply = "# Зустріч\n\nтекст\n"
    steps_text.summary(meeting)
    assert "{owner_context}" not in fake_llm.calls[0]["prompt"]
    assert "owner's note" not in fake_llm.calls[0]["prompt"]


@pytest.mark.parametrize("md,topic", [
    ("# Зустріч «A + B» — вижимка й аналіз\n", "A + B"),
    ("> ⚠️ x\n\n# Зустріч «Синк» — вижимка\n", "Синк"),
    ("# Інший заголовок\n", "Інший заголовок"),
    ("без заголовка\n", None),
])
def test_topic_of(md, topic):
    assert steps_text.topic_of(md) == topic


def test_summary_prompt_asks_for_tasks_after_tldr(meeting, fake_llm):
    (meeting / "transcript-clean.md").write_text("# Транскрипт\n")
    fake_llm.reply = "# Зустріч\n"
    steps_text.summary(meeting)
    prompt = fake_llm.calls[0]["prompt"]
    rules = prompt[:prompt.index("Example (style only)")]
    assert rules.index("## TL;DR") < rules.index("## Задачі") < rules.index("## Обговорені теми")
    assert "Готово, коли" in rules and "Задач не обговорювали." in rules
    example = prompt[prompt.index("Example (style only)"):]
    assert example.index("## TL;DR") < example.index("## Задачі") < example.index("## Обговорені теми")


def test_summary_prompt_asks_for_detail_and_unassigned_tasks(meeting, fake_llm):
    (meeting / "transcript-clean.md").write_text("# Транскрипт\n")
    fake_llm.reply = "# Зустріч\n"
    steps_text.summary(meeting)
    rules = fake_llm.calls[0]["prompt"].split("Example (style only)")[0]
    assert "nobody took" in rules and "не призначено · обговорили, ніхто не взяв" in rules
    assert "a minimum, not a target" in rules and "(03:35–06:10)" in rules
    assert "density" not in rules


def test_marks_ask_for_a_bookmarks_section(meeting, fake_llm):
    (meeting / "transcript-clean.md").write_text("# Транскрипт\n")
    m = json.loads((meeting / "meeting.json").read_text())
    m["marks"] = [215.4, 12.0, 3725]
    write_json(meeting / "meeting.json", m)
    fake_llm.reply = "# Зустріч\n"
    steps_text.summary(meeting)
    prompt = fake_llm.calls[0]["prompt"]
    assert "00:12, 03:35, 1:02:05" in prompt and "## Позначені моменти" in prompt


def test_no_marks_no_bookmarks_section(meeting, fake_llm):
    (meeting / "transcript-clean.md").write_text("# Транскрипт\n")
    fake_llm.reply = "# Зустріч\n"
    steps_text.summary(meeting)
    assert "Позначені моменти" not in fake_llm.calls[0]["prompt"]
