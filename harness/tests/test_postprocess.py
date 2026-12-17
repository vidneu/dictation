import json
from pathlib import Path

import pytest

from postprocess import PostProcessor, load_rules

FIXTURES = Path(__file__).resolve().parents[2] / "Tests" / "fixtures" / "postprocess-cases.json"
CASES = json.loads(FIXTURES.read_text(encoding="utf-8"))


def test_fixture_count():
    assert len(CASES) >= 30


@pytest.mark.parametrize("case", CASES, ids=[c["name"] for c in CASES])
def test_fixture(case):
    pp = PostProcessor(load_rules())
    assert [pp.process(t) for t in case["inputs"]] == case["expected"]
