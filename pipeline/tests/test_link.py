import json
from types import SimpleNamespace

import pytest

from conftest import FIXTURES
from earshot import transcribe
from earshot.audio import Chunk
from earshot.transcribe import Segment


class FakeClient:
    """Returns the hand-written diarized fixtures in order and records every call."""

    def __init__(self, responses):
        self.responses = list(responses)
        self.calls = []
        self.audio = SimpleNamespace(transcriptions=SimpleNamespace(create=self._create))

    def _create(self, **kw):
        self.calls.append(kw)
        return self.responses.pop(0)


def fixture(i):
    return json.loads((FIXTURES / f"diarized_system_{i}.json").read_text())


@pytest.fixture
def chunks(tmp_path, monkeypatch):
    monkeypatch.setattr(transcribe, "is_empty", lambda p: False)
    monkeypatch.setattr(transcribe, "clip_data_url", lambda chunks, s, e: f"data:audio/mpeg;base64,{s}-{e}")
    out = []
    for i, off in enumerate([0.0, 1200.0, 2400.0]):
        p = tmp_path / f"chunk-{i}.mp3"
        p.write_bytes(b"x")
        out.append(Chunk(path=p, offset=off, duration=1200.0))
    return out


def test_link_assigns_s_ids_in_first_appearance_order(chunks, tmp_path):
    client = FakeClient([fixture(0)])
    segs = transcribe.transcribe_track("system", chunks[:1], tmp_path / "work", client)
    assert [s.speaker for s in segs] == ["S1", "S2", "S1", "S2"]
    assert "known_speaker_names" not in client.calls[0]


def test_link_keeps_id_when_reference_name_returned(chunks, tmp_path):
    client = FakeClient([fixture(0), fixture(1)])
    segs = transcribe.transcribe_track("system", chunks[:2], tmp_path / "work", client)
    second = [s for s in segs if s.start >= 1200]
    assert second[0].speaker == "S1" and second[0].start == 1200.0 and second[0].source == "system"
    assert second[2].speaker == "S2"
    call = client.calls[1]
    assert call["known_speaker_names"] == ["S1", "S2"]
    assert all(r.startswith("data:audio/mpeg;base64,") for r in call["known_speaker_references"])


def test_link_new_label_gets_next_id(chunks, tmp_path):
    client = FakeClient([fixture(0), fixture(1), fixture(2)])
    segs = transcribe.transcribe_track("system", chunks, tmp_path / "work", client)
    second = [s for s in segs if 1200 <= s.start < 2400]
    assert second[1].speaker == "S3"          # label "A" in chunk 2 is new
    third = [s for s in segs if s.start >= 2400]
    assert [s.speaker for s in third] == ["S2", "S3", "S1"]


def test_refs_limited_to_4_and_3_to_8_seconds():
    segs = []
    t = 0.0
    for n, length in enumerate([7.5, 7, 6.5, 6, 5]):  # five speakers; S1 talks most
        sp = f"S{n + 1}"
        segs.append(Segment(t, t + length, sp, "x", "system")); t += length + 1
        segs.append(Segment(t, t + 2, sp, "short", "system")); t += 3      # < 3 s: never a ref
    segs.append(Segment(t, t + 30, "S1", "too long", "system")); t += 31    # > 10 s: never a ref
    segs.append(Segment(t, t + 6, "S2", "overlapped", "system"))
    segs.append(Segment(t + 1, t + 4, "S3", "talks over", "system"))       # overlap: not clean
    refs = transcribe.pick_refs(segs)
    assert [r.speaker for r in refs] == ["S1", "S2", "S3", "S4"]
    assert all(3 <= r.end - r.start <= 8 for r in refs)
    assert refs[0].end - refs[0].start == 7.5 and refs[1].text == "x"
    # A 10 s segment (it encoded to 10.08 s and the API rejected it) is never a reference.
    assert transcribe.pick_refs([Segment(0, 10, "S9", "ten", "system")]) == []


def test_empty_system_track_skips_api(chunks, tmp_path, monkeypatch):
    monkeypatch.setattr(transcribe, "is_empty", lambda p: True)
    client = FakeClient([])
    assert transcribe.transcribe_track("system", chunks, tmp_path / "work", client) == []
    assert client.calls == []


def test_resume_skips_cached_chunks(chunks, tmp_path):
    work = tmp_path / "work"
    first = transcribe.transcribe_track("system", chunks[:2], work, FakeClient([fixture(0), fixture(1)]))
    client = FakeClient([fixture(2)])
    again = transcribe.transcribe_track("system", chunks, work, client)
    assert len(client.calls) == 1                      # only chunk 3 was sent
    assert again[: len(first)] == first                # cached chunks link the same way
    assert (work / "system-0.json").exists() and (work / "system-2.json").exists()


def test_mic_dominant_label_becomes_me(chunks, tmp_path):
    resp = {"segments": [
        {"start": 0, "end": 30, "speaker": "A", "text": "я говорю довго"},
        {"start": 31, "end": 33, "speaker": "B", "text": "луна з динаміка"}]}
    segs = transcribe.transcribe_track("mic", chunks[:1], tmp_path / "work", FakeClient([resp]))
    assert [s.speaker for s in segs] == ["ME", transcribe.MIC_OTHER]
    assert all(s.source == "mic" for s in segs)


def test_clip_data_url_cuts_real_audio(tmp_path):
    import base64
    import subprocess
    src = tmp_path / "c.mp3"
    subprocess.run(["ffmpeg", "-nostdin", "-v", "error", "-f", "lavfi", "-i", "sine=frequency=400", "-t", "10",
                    "-ac", "1", "-ar", "16000", str(src)], check=True)
    chunks = [Chunk(src, 0.0, 10.0), Chunk(src, 10.0, 10.0)]
    url = transcribe.clip_data_url(chunks, 12.0, 16.0)       # lives in chunk 2 at 2..6 s
    long = base64.b64decode(transcribe.clip_data_url(chunks, 0.0, 9.9).split(",", 1)[1])
    (tmp_path / "long.mp3").write_bytes(long)
    got = subprocess.run(["ffprobe", "-v", "error", "-show_entries", "format=duration", "-of", "csv=p=0",
                          str(tmp_path / "long.mp3")], capture_output=True, text=True).stdout
    assert float(got) <= 8.2                                  # clips are capped well under the API's 10 s
    data = base64.b64decode(url.split(",", 1)[1])
    clip = tmp_path / "clip.mp3"
    clip.write_bytes(data)
    out = subprocess.run(["ffprobe", "-v", "error", "-show_entries", "format=duration", "-of", "csv=p=0",
                          str(clip)], capture_output=True, text=True).stdout
    assert abs(float(out) - 4.0) < 0.15
