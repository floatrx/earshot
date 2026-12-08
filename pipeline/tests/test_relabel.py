import json

from earshot import cli, llm, relabel, steps_text
from earshot.contracts import load_speakers, save_speakers
from earshot.status import STEPS, Status

CLEAN = ("# Транскрипт — Acme · 2026-12-08 · Zoom\n\n**[00:01] Андрій:** привіт\n\n"
         "**[00:05] Спікер B:** я Оля, дизайнер\n\n**[00:09] Тарас:** ок, Спікер B каже правду\n")
SUMMARY = ("# Зустріч «Х»\n\n| Хто | Роль |\n|---|---|\n| **Тарас** | PM |\n| **Спікер B** | невідомо |\n\n"
           "## TL;DR\n\n1. Спікер B скине макети.\n")


def setup(d):
    (d / "work").mkdir(exist_ok=True)
    (d / "transcript-clean.md").write_text(CLEAN, encoding="utf-8")
    (d / "summary.md").write_text(SUMMARY, encoding="utf-8")
    (d / "work/labels.json").write_text(json.dumps({"ME": "Андрій", "S1": "Тарас", "S2": "Спікер B"}, ensure_ascii=False))
    sp = load_speakers(d)
    s2 = sp.by_id()["S2"]
    s2.name, s2.role, s2.confirmed, s2.confidence = "Оля", "Дизайнер", True, 1.0
    save_speakers(d, sp)


def test_relabel_rewrites_names_and_role_without_llm(meeting_dir, monkeypatch):
    setup(meeting_dir)
    monkeypatch.setattr(llm, "run", lambda *a, **k: (_ for _ in ()).throw(AssertionError("no LLM on relabel")))
    relabel.relabel(meeting_dir)
    clean = (meeting_dir / "transcript-clean.md").read_text(encoding="utf-8")
    assert "**[00:05] Оля:** я Оля, дизайнер" in clean and "Спікер B" not in clean
    summary = (meeting_dir / "summary.md").read_text(encoding="utf-8")
    assert "| **Оля** | Дизайнер |" in summary and "1. Оля скине макети." in summary
    assert "Спікер B" not in summary
    assert json.loads((meeting_dir / "work/labels.json").read_text())["S2"] == "Оля"


def test_relabel_drops_warning_line_when_all_known(meeting_dir):
    setup(meeting_dir)
    (meeting_dir / "summary.md").write_text("> ⚠️ Учасники не розпізнані: 1\n\n" + SUMMARY, encoding="utf-8")
    relabel.relabel(meeting_dir)
    assert not (meeting_dir / "summary.md").read_text(encoding="utf-8").startswith("> ⚠️")


def test_cli_relabel_reruns_only_render_and_telegram(meeting_dir, monkeypatch):
    setup(meeting_dir)
    st = Status.load(meeting_dir)
    for s in STEPS:
        st.mark(s, "done")
    calls = []
    monkeypatch.setattr(cli, "STEP_FUNCS", {s: (lambda s: lambda d: calls.append(s))(s) for s in STEPS})
    assert cli.main([str(meeting_dir), "--relabel"]) == 0
    assert calls == ["render", "telegram"]
    assert Status.load(meeting_dir).unknownSpeakers == load_speakers(meeting_dir).unknown_count


def test_clean_writes_label_map(meeting_dir, monkeypatch):
    from earshot.merge import speakers_of
    from earshot.transcribe import Segment, save_segments
    segs = [Segment(0, 5, "ME", "a", "mic"), Segment(6, 12, "S1", "b", "system")]
    (meeting_dir / "work").mkdir()
    save_segments(meeting_dir / "work/segments.json", segs)
    save_speakers(meeting_dir, speakers_of(segs, "Андрій"))
    monkeypatch.setattr(llm, "run", lambda prompt, cwd, schema=None, tier="smart": "x")
    steps_text.clean(meeting_dir)
    assert json.loads((meeting_dir / "work/labels.json").read_text()) == {"ME": "Андрій", "S1": "Спікер A"}


def test_organizer_role_allowed():
    assert "Організатор" in steps_text.ROLES
