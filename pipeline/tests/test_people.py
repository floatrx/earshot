import json

from earshot import avatars, render, steps_text
from earshot.contracts import Person, Teammate, load_people


def _people(root, people):
    (root / "people.json").write_text(json.dumps({"version": 1, "people": people}, ensure_ascii=False), encoding="utf-8")


def test_missing_directory_is_empty(tmp_path):
    assert load_people(tmp_path) == []


def test_directory_face_wins_everywhere_and_aliases_match(tmp_path):
    _people(tmp_path, [{"name": "Андрій", "avatar": 9, "aliases": ["Andrew"]}])
    people = load_people(tmp_path)
    roster = [Person(name="Andrew", avatar=3)]
    assert avatars.face_for("andrew", roster, people) == 9
    assert avatars.face_for("Андрій", [], people) == 9
    assert avatars.face_for("Тарас", roster, people) == avatars.index_for("Тарас")


def test_naming_roster_merges_project_roles_over_global(meeting_dir):
    root = meeting_dir.parent
    (root / "project.json").write_text(
        '{"version": 1, "name": "P", "people": [{"name": "Остап", "role": "Клієнт"}]}', encoding="utf-8")
    _people(root.parent, [{"name": "Остап", "role": "TL", "aliases": ["Alex"]}, {"name": "Ірина", "role": "Аналітик"}])
    text = steps_text._roster(meeting_dir)
    assert "- Остап (Клієнт; also called Alex)" in text      # the project's role wins
    assert "- Ірина (Аналітик)" in text                       # a global person is still a candidate
    assert text.count("Остап") == 1


def test_pdf_face_comes_from_the_directory(meeting_dir):
    _people(meeting_dir.parent.parent, [{"name": "Тарас", "avatar": 11}])
    html = render.page("**Учасники:**\n\n| Хто | Роль |\n|---|---|\n| **Тарас** | PM |\n", meeting_dir)
    assert avatars.data_url(11) in html
