import json

from conftest import FIXTURES
from earshot import avatars
from earshot.contracts import Person, load_project


def test_index_matches_fixture():
    for row in json.loads((FIXTURES / "avatar-index.json").read_text(encoding="utf-8")):
        assert avatars.index_for(row["name"]) == row["index"], row


def test_case_and_spaces_do_not_change_the_face():
    assert avatars.index_for("Тарас") == avatars.index_for("тарас") == avatars.index_for("  Тарас ")


def test_roster_override_wins():
    roster = [Person(name="Остап", role="TL", avatar=70)]
    assert avatars.face_for("остап", roster) == 70 % avatars.COUNT
    assert avatars.face_for("Тарас", roster) == avatars.index_for("Тарас")


def test_every_index_has_a_file():
    for i in range(avatars.COUNT):
        assert avatars.svg_path(i).read_bytes().startswith(b"<svg"), i
    assert avatars.data_url(3).startswith("data:image/svg+xml;base64,")


def test_project_json_accepts_avatar(tmp_path):
    p = tmp_path / "project.json"
    p.write_text('{"version": 1, "name": "Acme", "people": [{"name": "Остап", "avatar": 5}]}', encoding="utf-8")
    assert load_project(p).people[0].avatar == 5
