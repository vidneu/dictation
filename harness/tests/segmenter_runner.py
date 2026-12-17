"""Turns a segmenter fixture timeline into events; shared by tests and fixture tooling."""
from segmenter_sim import Segmenter, SegmenterConfig

FRAME = 480  # samples per fixture frame = 30 ms at 16 kHz
RATE = 16_000
KINDS = {"preview": "preview", "commit": "commit", "forced_split": "forcedSplit"}


def run_case(case: dict) -> list[dict]:
    cfg = SegmenterConfig(**case.get("config", {}))
    seg = Segmenter(cfg)
    out: list[dict] = []

    def record(events, at):
        for kind, samples in events:
            assert len(samples) % FRAME == 0
            first = int(samples[0])
            frames = len(samples) // FRAME
            # Every event must be a contiguous run of fixture frames.
            for j in range(frames):
                chunk = samples[j * FRAME:(j + 1) * FRAME]
                assert all(v == float(first + j) for v in chunk)
            out.append({"type": KINDS[kind], "at": at, "first": first, "frames": frames})

    i = 0
    for state, count in case["timeline"]:
        for _ in range(count):
            frame = [float(i)] * FRAME
            record(seg.push(frame, state == "speech", i * FRAME / RATE), i)
            i += 1
    if case.get("stop"):
        record(seg.stop(), -1)
    return out
