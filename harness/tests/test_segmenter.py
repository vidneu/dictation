import json
import random
from pathlib import Path

import pytest

from segmenter_runner import FRAME, RATE, run_case
from segmenter_sim import Segmenter, SegmenterConfig

FIXTURES = Path(__file__).resolve().parents[2] / "Tests" / "fixtures" / "segmenter-cases.json"
CASES = json.loads(FIXTURES.read_text(encoding="utf-8"))


def test_defaults_match_the_plan():
    cfg = SegmenterConfig()
    assert (cfg.preview_interval, cfg.commit_silence, cfg.breath_pause,
            cfg.max_utterance, cfg.sample_rate) == (0.5, 1.0, 0.3, 14.0, 16_000)


@pytest.mark.parametrize("case", CASES, ids=[c["name"] for c in CASES])
def test_fixture(case):
    assert run_case(case) == case["expected"]


def test_random_timelines_lose_and_duplicate_no_speech():
    """Every speech frame ends up in exactly one commit/forced_split event."""
    rng = random.Random(1234)
    for _ in range(300):
        timeline = [[rng.choice(["speech", "silence"]), rng.randint(1, 200)]
                    for _ in range(rng.randint(1, 12))]
        case = {"timeline": timeline, "stop": True,
                "config": {"preview_interval": rng.choice([0.5, 1.0, 2.0]),
                           "max_utterance": rng.choice([2.0, 5.0, 14.0])}}
        events = run_case(case)

        speech_frames, i = set(), 0
        for state, count in timeline:
            if state == "speech":
                speech_frames.update(range(i, i + count))
            i += count

        seen = []
        for e in events:
            if e["type"] != "preview":
                seen.extend(range(e["first"], e["first"] + e["frames"]))
        assert len(seen) == len(set(seen)), "duplicated frame"
        assert speech_frames <= set(seen), "lost speech frame"
        # Longest allowed event: max_utterance plus one frame.
        limit = case["config"]["max_utterance"] / (FRAME / RATE) + 1
        assert all(e["frames"] <= limit for e in events if e["type"] != "preview")
