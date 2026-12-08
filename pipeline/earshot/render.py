"""Markdown → HTML (markdown-it-py) → PDF (headless Chrome)."""
from __future__ import annotations

import os
import subprocess
import tempfile
from pathlib import Path

from markdown_it import MarkdownIt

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
@media screen and (prefers-color-scheme: dark) {
  body { background: #1e1e1e; color: #e6e6e6; }
  h2, hr { border-color: #3a3a3a; } th, td { border-color: #444; } th { background: #2a2a2a; }
  blockquote { background: #3a3220; border-left-color: #e0a800; } code { background: #2c2c2c; }
}
"""

_md = MarkdownIt("commonmark", {"breaks": True, "html": False}).enable("table")


def md_to_html(src: str) -> str:
    return _md.render(src)


def page(src: str) -> str:
    return f"<!doctype html><meta charset=utf-8><style>{CSS}</style>{md_to_html(src)}"


def html_to_pdf(html: Path, pdf: Path) -> None:
    if not Path(CHROME).exists():
        raise StepError("Google Chrome is not installed (needed to render PDFs)", retryable=False)
    with tempfile.TemporaryDirectory(prefix="earshot-chrome-") as profile:
        p = subprocess.run([CHROME, "--headless=new", "--disable-gpu", "--no-pdf-header-footer",
                            f"--user-data-dir={profile}", f"--print-to-pdf={pdf}", html.as_uri()],
                           capture_output=True, text=True, timeout=180, stdin=subprocess.DEVNULL)
    if p.returncode != 0 or not pdf.exists() or pdf.read_bytes()[:5] != b"%PDF-":
        raise StepError(f"Chrome failed to print {pdf.name} (exit {p.returncode})", retryable=False)


def render(d: Path) -> None:
    d = Path(d)
    work = d / "work"
    work.mkdir(exist_ok=True)
    for stem in ("summary", "transcript-clean"):
        html = (d if stem == "summary" else work) / f"{stem}.html"
        tmp = html.with_suffix(".html.tmp")
        tmp.write_text(page((d / f"{stem}.md").read_text(encoding="utf-8")), encoding="utf-8")
        os.replace(tmp, html)
        html_to_pdf(html, d / f"{stem}.pdf")
