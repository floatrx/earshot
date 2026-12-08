from earshot import merge
from earshot.transcribe import MIC_OTHER, Segment


def S(start, end, sp, text="t", src="system"):
    return Segment(start, end, sp, text, src)


def test_offsets_shift_segments():
    turns, _ = merge.build([S(1, 2, "ME", "a", "mic")], [S(5, 6, "S1", "b")], {"mic": 0.5, "system": 0.25}, "Я")
    assert [(t.start, t.speaker) for t in turns] == [(1.5, "ME"), (5.25, "S1")]


def test_mic_echo_dropped_when_overlap_over_50pct():
    system = [S(10, 20, "S1", "система говорить")]
    mic = [S(12, 18, MIC_OTHER, "луна", "mic"),       # 100 % inside a system segment → echo
           S(18, 24, MIC_OTHER, "мій хвіст", "mic"),  # 2/6 overlap → kept as ME
           S(30, 35, "ME", "моє", "mic")]
    turns, _ = merge.build(mic, system, {}, "Я")
    texts = [(t.speaker, t.text) for t in turns]
    assert ("ME", "луна") not in texts and (MIC_OTHER, "луна") not in texts
    assert ("ME", "мій хвіст") in texts and ("ME", "моє") in texts


def test_turns_join_same_speaker_gap_under_1_5s():
    system = [S(0, 2, "S1", "раз"), S(3, 4, "S1", "два"), S(6, 7, "S1", "три"), S(7.5, 8, "S2", "інший")]
    turns, _ = merge.build([], system, {}, "Я")
    assert [(t.speaker, t.text, t.start, t.end) for t in turns] == [
        ("S1", "раз два", 0, 4), ("S1", "три", 6, 7), ("S2", "інший", 7.5, 8)]


def test_samples_four_longest_3_to_12s():
    system = [S(0, 2, "S1", "short"), S(100, 113, "S1", "too long"),
              S(200, 210, "S1", "ten"), S(400, 409, "S1", "nine"), S(600, 608, "S1", "eight"),
              S(800, 807, "S1", "seven"), S(1000, 1006, "S1", "six")]
    _, speakers = merge.build([], system, {}, "Я")
    s1 = speakers.by_id()["S1"]
    assert [x.text for x in s1.samples] == ["ten", "nine", "eight", "seven"]  # in time order
    assert s1.talkSeconds == 2 + 13 + 10 + 9 + 8 + 7 + 6
    assert s1.confirmed is False and s1.name is None


def test_speakers_include_me_confirmed():
    _, speakers = merge.build([S(0, 5, "ME", "я", "mic")], [S(6, 9, "S1")], {}, "Андрій")
    me = speakers.by_id()["ME"]
    assert me.name == "Андрій" and me.confirmed and me.source == "mic" and me.samples == []
    assert speakers.unknown_count == 1


def test_raw_timestamp_format_hours(tmp_path):
    turns, _ = merge.build([], [S(65, 70, "S1", "раз"), S(3725, 3730, "S2", "два")], {}, "Я")
    merge.write_raw(tmp_path, turns)
    lines = [l for l in (tmp_path / "transcript-raw.md").read_text().splitlines() if l]
    assert lines == ["**[01:05] S1:** раз", "**[1:02:05] S2:** два"]
