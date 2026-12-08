from pathlib import Path

import pytest

from earshot import render


def test_nested_lists_render_nested():
    html = render.md_to_html("- top\n  - inner\n  - inner 2\n- next\n")
    assert "<li>top\n<ul>" in html or "<li>top<ul>" in html.replace("\n", "")
    assert html.count("<ul>") == 2


def test_tables_render():
    html = render.md_to_html("| Хто | Роль |\n|---|---|\n| **Тарас** | PM |\n")
    assert "<table>" in html and "<th>Хто</th>" in html and "<strong>Тарас</strong>" in html


def test_html_is_escaped_not_passed_through():
    assert "<script>" not in render.md_to_html("<script>alert(1)</script>")


@pytest.mark.skipif(not Path(render.CHROME).exists(), reason="Google Chrome not installed")
def test_render_writes_html_and_pdfs(meeting_dir):
    (meeting_dir / "summary.md").write_text("# Зустріч\n\n- раз\n  - два\n", encoding="utf-8")
    (meeting_dir / "transcript-clean.md").write_text("# Транскрипт\n\n**[00:01] Я:** привіт\n", encoding="utf-8")
    render.render(meeting_dir)
    assert "<h1>Зустріч</h1>" in (meeting_dir / "summary.html").read_text(encoding="utf-8")
    for pdf in ("summary.pdf", "transcript-clean.pdf"):
        assert (meeting_dir / pdf).read_bytes()[:5] == b"%PDF-"


def test_page_has_screen_only_dark_mode():
    css = render.page("# x")
    assert "@media screen and (prefers-color-scheme: dark)" in css   # PDFs print with the light theme


def test_screen_view_has_inner_padding_but_print_keeps_page_margins():
    css = render.page("# x")
    assert "@media screen {" in css and "padding: 22px 32px 40px" in css
    assert "@page { size: A4; margin: 16mm 14mm; }" in css


SUMMARY = ("# Зустріч\n\n**Учасники:**\n\n| Хто | Роль |\n|---|---|\n| **Андрій** | власник запису |\n"
           "| **Тарас** | PM |\n| **Спікер B** | невідомо |\n\n## Рішення\n\n| # | Що |\n|---|---|\n| 1 | **Тарас** |\n")


def _face_src(i):
    from earshot import avatars
    return f'<img class="face" alt="" src="{avatars.data_url(i)}"><strong>'


def test_participants_get_faces_unknown_get_question_mark(meeting_dir):
    from earshot import avatars
    html = render.page(SUMMARY, meeting_dir)
    assert _face_src(avatars.index_for("Тарас")) + "Тарас</strong>" in html
    assert _face_src(avatars.index_for("Андрій")) + "Андрій</strong>" in html
    assert '<span class="face unknown">?</span><strong>Спікер B</strong>' in html
    assert html.count('class="face') == 3          # the second table is left alone


def test_face_follows_relabel(meeting_dir):
    from earshot import avatars
    (meeting_dir / "work").mkdir(exist_ok=True)
    (meeting_dir / "work" / "labels.json").write_text('{"ME": "Андрій", "S1": "Олег", "S2": "Спікер B"}')
    html = render.page(SUMMARY.replace("**Тарас**", "**Олег**"), meeting_dir)
    assert _face_src(avatars.index_for("Олег")) + "Олег</strong>" in html


def test_roster_avatar_overrides_hash(meeting_dir):
    (meeting_dir.parent / "project.json").write_text(
        '{"version": 1, "name": "P", "people": [{"name": "тарас", "avatar": 7}]}', encoding="utf-8")
    assert _face_src(7) + "Тарас</strong>" in render.page(SUMMARY, meeting_dir)


def test_page_without_meeting_has_no_faces():
    assert 'class="face' not in render.page(SUMMARY)


@pytest.mark.skipif(not Path(render.CHROME).exists(), reason="Google Chrome not installed")
def test_render_accepts_a_relative_meeting_dir(meeting_dir, monkeypatch):
    (meeting_dir / "summary.md").write_text("# Зустріч\n", encoding="utf-8")
    (meeting_dir / "transcript-clean.md").write_text("# Транскрипт\n", encoding="utf-8")
    monkeypatch.chdir(meeting_dir.parent)
    render.render(Path(meeting_dir.name))
    assert (meeting_dir / "summary.pdf").read_bytes()[:5] == b"%PDF-"
