import json
import shutil
from pathlib import Path

import pytest

FIXTURES = Path(__file__).parent / "fixtures"


@pytest.fixture
def meeting_dir(tmp_path: Path) -> Path:
    """A meeting folder holding copies of the contract fixtures."""
    # <root>/<project>/<meeting>: root-level files (people.json) stay inside this test's tmp_path.
    d = tmp_path / "Meetings" / "Acme" / "2026-12-08 1430 Zoom"
    d.mkdir(parents=True)
    for name in ("meeting.json", "speakers.json"):
        shutil.copy(FIXTURES / name, d / name)
    return d


def write_json(path: Path, data: dict) -> None:
    path.write_text(json.dumps(data, ensure_ascii=False), encoding="utf-8")
