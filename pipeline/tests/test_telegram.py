import io
import json
import urllib.error

import pytest

from earshot import telegram
from earshot.errors import StepError
from earshot.status import Status


@pytest.fixture
def ready(meeting_dir, monkeypatch):
    for name in ("summary.pdf", "transcript-clean.pdf"):
        (meeting_dir / name).write_bytes(b"%PDF-1.4 test")
    monkeypatch.setattr(telegram.secrets, "telegram", lambda: ("123456:SECRET-token", "42"))
    return meeting_dir


def unknown(d, n):
    st = Status.load(d)
    st.unknownSpeakers = n
    st.save()


def test_caption_with_unknown_count(ready):
    unknown(ready, 2)
    cap = telegram.caption(ready, rerun=False)
    assert cap.splitlines()[0] == "📝 Acme · 2026-12-08 · Zoom · 62 хв"
    assert cap.splitlines()[1] == "⚠️ Учасники не розпізнані: 2"


def test_caption_without_unknown_has_one_line(ready):
    assert telegram.caption(ready, rerun=False) == "📝 Acme · 2026-12-08 · Zoom · 62 хв"


def test_caption_rerun_prefix(ready):
    assert telegram.caption(ready, rerun=True).startswith("🔄 Оновлена версія\n📝 Acme")


def test_send_posts_two_documents_and_bumps_version(ready, monkeypatch):
    sent = []

    class Resp(io.BytesIO):
        def __enter__(self): return self
        def __exit__(self, *a): return False

    def fake_urlopen(req, timeout):
        sent.append((req.full_url, req.data))
        return Resp(json.dumps({"ok": True}).encode())

    monkeypatch.setattr(telegram.urllib.request, "urlopen", fake_urlopen)
    assert telegram.send(ready, rerun=False) == "sent"
    assert [u.rsplit("/", 1)[1] for u, _ in sent] == ["sendDocument", "sendDocument"]
    assert b'filename="summary.pdf"' in sent[0][1] and b'filename="transcript-clean.pdf"' in sent[1][1]
    assert "📝 Acme".encode() in sent[0][1]
    assert Status.load(ready).telegramSentVersion == 1


def test_send_error_is_redacted(ready, monkeypatch):
    url = "https://api.telegram.org/bot123456:SECRET-token/sendDocument"

    def boom(req, timeout):
        raise urllib.error.HTTPError(url, 502, f"Bad Gateway at {url}", {}, io.BytesIO(b"{}"))

    monkeypatch.setattr(telegram.urllib.request, "urlopen", boom)
    with pytest.raises(StepError) as e:
        telegram.send(ready, rerun=False)
    assert "SECRET" not in str(e.value) and "123456" not in str(e.value)
    assert e.value.retryable


def test_telegram_skipped_without_secrets(ready, monkeypatch):
    monkeypatch.setattr(telegram.secrets, "telegram", lambda: None)
    monkeypatch.setattr(telegram.urllib.request, "urlopen", lambda *a, **k: pytest.fail("must not send"))
    assert telegram.send(ready, rerun=False) == "skipped"


def test_caption_names_the_call_by_title_then_topic(ready):
    m = json.loads((ready / "meeting.json").read_text())
    m["topic"] = "Паттерн аналітики"
    (ready / "meeting.json").write_text(json.dumps(m, ensure_ascii=False))
    assert telegram.caption(ready, rerun=False) == "📝 Acme · 2026-12-08 · Паттерн аналітики · 62 хв"
    m["title"] = "Синк з TL"
    (ready / "meeting.json").write_text(json.dumps(m, ensure_ascii=False))
    assert telegram.caption(ready, rerun=False) == "📝 Acme · 2026-12-08 · Синк з TL · 62 хв"


def test_a_retry_after_a_failed_transcript_never_resends_the_summary(ready, monkeypatch):
    sent, fail = [], {"transcript": True}

    class Resp(io.BytesIO):
        def __enter__(self): return self
        def __exit__(self, *a): return False

    def flaky(req, timeout):
        name = "summary" if b'filename="summary.pdf"' in req.data else "transcript"
        if name == "transcript" and fail.pop("transcript", False):
            raise urllib.error.HTTPError(req.full_url, 502, "Bad Gateway", {}, io.BytesIO(b"{}"))
        sent.append(name)
        return Resp(json.dumps({"ok": True}).encode())

    monkeypatch.setattr(telegram.urllib.request, "urlopen", flaky)
    with pytest.raises(StepError):
        telegram.send(ready, rerun=False)
    assert sent == ["summary"] and Status.load(ready).telegramSentVersion == 0
    assert telegram.send(ready, rerun=False) == "sent"
    assert sent == ["summary", "transcript"]                  # the summary went out once
    st = Status.load(ready)
    assert st.telegramSentVersion == 1 and st.telegramSentFiles == []
