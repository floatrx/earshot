import json

import pytest

from conftest import FIXTURES, write_json
from earshot.contracts import ContractError, load_meeting, load_project, load_speakers, save_speakers


def test_meeting_json_rejects_unknown_version(meeting_dir):
    data = json.loads((meeting_dir / "meeting.json").read_text())
    data["version"] = 2
    write_json(meeting_dir / "meeting.json", data)
    with pytest.raises(ContractError, match="version"):
        load_meeting(meeting_dir)


def test_meeting_rejects_unknown_key(meeting_dir):
    data = json.loads((meeting_dir / "meeting.json").read_text())
    data["surprise"] = 1
    write_json(meeting_dir / "meeting.json", data)
    with pytest.raises(ContractError, match="surprise"):
        load_meeting(meeting_dir)


def test_meeting_fixtures_load(meeting_dir):
    m = load_meeting(meeting_dir)
    assert m.mode == "call" and m.tracks["mic"] == "mic.caf" and m.trackStartOffsets["system"] == 0.018
    imp = load_meeting(FIXTURES / "meeting-import.json")
    assert imp.mode == "import" and imp.endedAt is None and "mic" not in imp.tracks


def test_project_fixture_loads():
    p = load_project(FIXTURES / "project.json")
    assert p.name == "Acme" and p.people[0].role == "PM" and p.lastBundleIds == ["us.zoom.xos"]


def test_speaker_unknown_when_unconfirmed_and_confidence_below_0_7(meeting_dir):
    sp = {s.id: s for s in load_speakers(meeting_dir).speakers}
    assert not sp["ME"].unknown           # confirmed
    assert not sp["S1"].unknown           # unconfirmed but 0.82
    assert sp["S2"].unknown               # unconfirmed and 0.3
    sp["S2"].confirmed = True
    assert not sp["S2"].unknown


def test_speakers_round_trip(meeting_dir):
    sp = load_speakers(meeting_dir)
    sp.speakers[2].name = "Оля"
    save_speakers(meeting_dir, sp)
    again = load_speakers(meeting_dir)
    assert again.speakers[2].name == "Оля"
    assert again.speakers[1].samples[0].text == "я скину макети до п'ятниці"
    assert "п'ятниці" in (meeting_dir / "speakers.json").read_text(encoding="utf-8")  # no \\u escapes


def test_speaker_with_little_talk_is_not_unknown(meeting_dir):
    sp = load_speakers(meeting_dir)
    blip = sp.by_id()["S2"]
    blip.talkSeconds = 0.6                    # a 0.6 s diarization blip must not raise the ⚠️ badge
    assert not blip.unknown and sp.unknown_count == 0


def test_project_accepts_the_app_only_look_keys(tmp_path):
    from earshot.contracts import load_project
    p = tmp_path / "project.json"
    p.write_text('{"version": 1, "name": "Acme", "icon": "brain", "color": "teal"}', encoding="utf-8")
    assert load_project(p).icon == "brain"
