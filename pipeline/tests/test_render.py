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
