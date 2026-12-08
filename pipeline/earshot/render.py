"""Markdown → HTML (markdown-it-py) → PDF (headless Chrome)."""
from __future__ import annotations

import html as htmllib
import json
import os
import re
import subprocess
import tempfile
from pathlib import Path

from markdown_it import MarkdownIt

from . import avatars
from .contracts import load_people, load_project, load_speakers
from .errors import StepError

CHROME = "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
CSS = """
@page { size: A4; margin: 16mm 14mm; }
body { font-family: -apple-system, 'Helvetica Neue', Arial, sans-serif; font-size: 10.5pt; line-height: 1.5; color: #1a1a1a; }
h1 { font-size: 18pt; margin: 0 0 6pt; } h2 { font-size: 13.5pt; margin: 16pt 0 6pt; border-bottom: 1px solid #ddd; padding-bottom: 3pt; }
h3 { font-size: 11.5pt; margin: 12pt 0 4pt; }
table { border-collapse: collapse; width: 100%; margin: 6pt 0; font-size: 9pt; page-break-inside: auto; }
th, td { border: 1px solid #ccc; padding: 4pt 5pt; vertical-align: top; text-align: left; }
th { background: #f2f2f2; } tr { page-break-inside: avoid; }
blockquote { margin: 6pt 0; padding: 4pt 10pt; border-left: 3px solid #e0a800; background: #fff8e1; }
code { font-family: Menlo, monospace; font-size: 9pt; background: #f4f4f4; padding: 0 2pt; }
p { margin: 4pt 0; } hr { border: 0; border-top: 1px solid #ddd; margin: 12pt 0; }
body { margin: 0 auto; max-width: 820px; padding: 4pt 2pt; }
@media screen { body { padding: 22px 32px 40px; } }
.face { width: 24px; height: 24px; border-radius: 50%; background: #e9e9ea; vertical-align: middle; margin-right: 6px;
  display: inline-block; text-align: center; line-height: 24px; font-weight: 600; color: #555;
  -webkit-print-color-adjust: exact; print-color-adjust: exact; }
@media screen and (prefers-color-scheme: dark) {
  body { background: #1e1e1e; color: #e6e6e6; }
  h2, hr { border-color: #3a3a3a; } th, td { border-color: #444; } th { background: #2a2a2a; }
  blockquote { background: #3a3220; border-left-color: #e0a800; } code { background: #2c2c2c; }
}
"""

_md = MarkdownIt("commonmark", {"breaks": True, "html": False}).enable("table")


def md_to_html(src: str) -> str:
    return _md.render(src)


def page(src: str, d: Path | None = None) -> str:
    body = md_to_html(src)
    if d is not None:
        body = add_faces(body, d)
    return f"<!doctype html><meta charset=utf-8><style>{CSS}</style>{body}"


def _faces(d: Path) -> dict[str, int | None]:
    """Speaker label → face index; None for an unknown speaker."""
    from .steps_text import label  # local: steps_text is heavier and imports llm

    speakers = load_speakers(d)
    labels_file = d / "work" / "labels.json"
    labels = json.loads(labels_file.read_text(encoding="utf-8")) if labels_file.exists() else {}
    project = d.parent / "project.json"
    roster = load_project(project).people if project.exists() else []
    people = load_people(d.parent.parent)
    out: dict[str, int | None] = {}
    for sp in speakers.speakers:
        name = labels.get(sp.id) or label(sp.id, speakers)
        out[name] = None if sp.unknown else avatars.face_for(name, roster, people)
    return out


def add_faces(body: str, d: Path) -> str:
    """Puts a face before each bold name in the first table (the participants table of the summary)."""
    start = body.find("<table>")
    if start < 0 or not (d / "speakers.json").exists():
        return body
    end = body.find("</table>", start)
    faces = _faces(d)

    def face(m: re.Match) -> str:
        name = htmllib.unescape(m.group(1))
        if name not in faces:
            return m.group(0)
        i = faces[name]
        img = ('<span class="face unknown">?</span>' if i is None
               else f'<img class="face" alt="" src="{avatars.data_url(i)}">')
        return f"<td>{img}<strong>{m.group(1)}</strong>"

    table = re.sub(r"<td><strong>(.*?)</strong>", face, body[start:end])
    return body[:start] + table + body[end:]


def html_to_pdf(html: Path, pdf: Path) -> None:
    if not Path(CHROME).exists():
        raise StepError("Google Chrome is not installed (needed to render PDFs)", retryable=False)
    pdf.unlink(missing_ok=True)   # a stale PDF must not pass for a fresh one if Chrome writes nothing
    with tempfile.TemporaryDirectory(prefix="earshot-chrome-") as profile:
        try:
            p = subprocess.run([CHROME, "--headless=new", "--disable-gpu", "--no-pdf-header-footer",
                                f"--user-data-dir={profile}", f"--print-to-pdf={pdf}", html.as_uri()],
                               capture_output=True, text=True, timeout=180, stdin=subprocess.DEVNULL)
        except subprocess.TimeoutExpired as e:
            raise StepError(f"Chrome did not print {pdf.name} in 3 min", retryable=True) from e
    if p.returncode != 0 or not pdf.exists() or pdf.read_bytes()[:5] != b"%PDF-":
        raise StepError(f"Chrome failed to print {pdf.name} (exit {p.returncode})", retryable=False)


def render(d: Path) -> None:
    d = Path(d).resolve()   # Chrome needs a file:// URI, which a relative path cannot give
    work = d / "work"
    work.mkdir(exist_ok=True)
    for stem in ("summary", "transcript-clean"):
        html = (d if stem == "summary" else work) / f"{stem}.html"
        tmp = html.with_suffix(".html.tmp")
        src = (d / f"{stem}.md").read_text(encoding="utf-8")
        tmp.write_text(page(src, d if stem == "summary" else None), encoding="utf-8")
        os.replace(tmp, html)
        html_to_pdf(html, d / f"{stem}.pdf")
