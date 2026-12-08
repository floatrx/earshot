"""Send the PDFs to the owner's Telegram DM (sendDocument, multipart via urllib). Optional."""
from __future__ import annotations

import json
import urllib.error
import urllib.request
import uuid
from pathlib import Path

from . import secrets
from .contracts import load_meeting
from .errors import StepError
from .status import Status
from .steps_text import duration_label

FILES = ("summary.pdf", "transcript-clean.pdf")


def caption(d: Path, rerun: bool) -> str:
    m = load_meeting(d)
    lines = [f"📝 {m.project} · {m.startedAt[:10]} · {m.display_title} · {duration_label(d)}"]
    n = Status.load(d).unknownSpeakers
    if n:
        lines.append(f"⚠️ Учасники не розпізнані: {n}")
    if rerun:
        lines.insert(0, "🔄 Оновлена версія")
    return "\n".join(lines)


def _multipart(fields: dict[str, str], file_field: str, path: Path) -> tuple[bytes, str]:
    boundary = uuid.uuid4().hex
    out = bytearray()
    for k, v in fields.items():
        out += f'--{boundary}\r\nContent-Disposition: form-data; name="{k}"\r\n\r\n{v}\r\n'.encode()
    out += (f'--{boundary}\r\nContent-Disposition: form-data; name="{file_field}"; filename="{path.name}"\r\n'
            f"Content-Type: application/pdf\r\n\r\n").encode()
    out += path.read_bytes() + f"\r\n--{boundary}--\r\n".encode()
    return bytes(out), f"multipart/form-data; boundary={boundary}"


def _send_document(token: str, chat: str, path: Path, cap: str) -> None:
    body, ctype = _multipart({"chat_id": chat, "caption": cap}, "document", path)
    req = urllib.request.Request(f"https://api.telegram.org/bot{token}/sendDocument", data=body,
                                 headers={"Content-Type": ctype}, method="POST")
    try:
        with urllib.request.urlopen(req, timeout=120) as r:
            reply = json.loads(r.read() or b"{}")
    except urllib.error.HTTPError as e:
        retry = e.code == 429 or e.code >= 500
        raise StepError(secrets.redact(f"Telegram HTTP {e.code}: {e.reason} ({e.url})"), retryable=retry) from None
    except (urllib.error.URLError, TimeoutError, OSError) as e:
        raise StepError(secrets.redact(f"Telegram network error: {e}"), retryable=True) from None
    if not reply.get("ok"):
        raise StepError(secrets.redact(f"Telegram refused: {reply.get('description')}"), retryable=False)


def send(d: Path, rerun: bool) -> str:
    """Returns "sent", or "skipped" when Telegram is not configured on this machine."""
    d = Path(d)
    creds = secrets.telegram()
    if creds is None:
        return "skipped"
    token, chat = creds
    cap = caption(d, rerun)
    for i, name in enumerate(FILES):
        if name in Status.load(d).telegramSentFiles:
            continue   # went out before a retry; never send it twice
        _send_document(token, chat, d / name, cap if i == 0 else "Транскрипт")
        st = Status.load(d)
        st.telegramSentFiles.append(name)
        st.save()
    st = Status.load(d)
    st.telegramSentVersion += 1
    st.telegramSentFiles = []
    st.save()
    return "sent"
