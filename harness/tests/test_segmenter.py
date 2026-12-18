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
            cfg.max_utterance, cfg.sample_rate, cfg.min_speech) == (0.5, 1.0, 0.3, 14.0, 16_000, 0.5)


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
                "config": {"preview_interval": rng.choice([0.25, 0.5, 1.0, 2.0]),
                           "max_utterance": rng.choice([2.0, 5.0, 14.0]),
                           "min_speech": 0.0}}   # the filter drops speech on purpose; see the fixtures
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


def test_random_timelines_only_lose_speech_in_short_fresh_utterances():
    """With the default filter, anything dropped must belong to less than 0.5 s of speech."""
    rng = random.Random(99)
    for _ in range(300):
        timeline = [[rng.choice(["speech", "silence"]), rng.randint(1, 60)]
                    for _ in range(rng.randint(1, 14))]
        events = run_case({"timeline": timeline, "stop": True})
        kept = set()
        for e in events:
            if e["type"] != "preview":
                kept.update(range(e["first"], e["first"] + e["frames"]))
        # Group speech frames into utterances the way the segmenter sees them: separated by >= 1 s of silence.
        i, utterances, current, gap = 0, [], [], 0
        for state, count in timeline:
            for _ in range(count):
                if state == "speech":
                    current.append(i); gap = 0
                elif current:
                    gap += 1
                    if gap * FRAME / RATE >= 1.0:
                        utterances.append(current); current = []
                i += 1
        if current:
            utterances.append(current)
        for frames in utterances:
            lost = [f for f in frames if f not in kept]
            if lost:
                assert len(frames) * FRAME / RATE < 0.5 + 1e-9, "a long utterance lost speech"
