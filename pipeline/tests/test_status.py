import json

from earshot.status import STEPS, Status


def test_reset_from_clean_keeps_earlier_done(tmp_path):
    st = Status.load(tmp_path)
    for step in STEPS:
        st.mark(step, "done")
    st.reset_from("clean")
    states = {s: st.state(s) for s in STEPS}
    assert states == {"encode": "done", "transcribe": "done", "merge": "done", "clean": "pending",
                      "summary": "pending", "render": "pending", "telegram": "pending"}
    # Persisted, not only in memory.
    assert Status.load(tmp_path).state("clean") == "pending"


def test_first_pending_skips_done(tmp_path):
    st = Status.load(tmp_path)
    assert st.first_pending() == "encode"
    st.mark("encode", "done")
    st.mark("transcribe", "failed", error="boom", retryable=True)
    assert st.first_pending() == "transcribe"
    for step in STEPS:
        st.mark(step, "done")
    assert st.first_pending() is None


def test_mark_failed_stores_redacted_error(tmp_path):
    st = Status.load(tmp_path)
    st.mark("telegram", "failed", error="HTTPError for /bot123:ABC/sendDocument key sk-xyz", retryable=False)
    raw = (tmp_path / "status.json").read_text()
    assert "123:ABC" not in raw and "sk-xyz" not in raw
    step = json.loads(raw)["steps"]["telegram"]
    assert step["error"] == "HTTPError for /bot<REDACTED>/sendDocument key sk-<REDACTED>"
    assert step["retryable"] is False and step["state"] == "failed" and "at" in step


def test_status_fixture_loads(tmp_path):
    from conftest import FIXTURES
    import shutil
    shutil.copy(FIXTURES / "status.json", tmp_path / "status.json")
    st = Status.load(tmp_path)
    assert st.first_pending() == "transcribe"
