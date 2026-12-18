"""Word error rate of one or more models on test clips.

A clips folder holds pairs `name.wav` (16 kHz mono 16-bit) and `name.txt`
(reference text). Clips and references stay on this machine; only the WER
table is printed, never the transcripts.
"""
from __future__ import annotations

import argparse
import re
from pathlib import Path


def normalize(text: str) -> list[str]:
    """Lowercase, drop punctuation, split into words. Umlauts and ß are kept."""
    return re.sub(r"[^\w\s]", " ", text.lower().replace("_", " ")).split()


def wer(reference: str, hypothesis: str) -> float:
    ref, hyp = normalize(reference), normalize(hypothesis)
    if not ref:
        return 0.0 if not hyp else 1.0
    prev = list(range(len(hyp) + 1))
    for i, r in enumerate(ref, 1):
        cur = [i]
        for j, h in enumerate(hyp, 1):
            cur.append(min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + (r != h)))
        prev = cur
    return prev[-1] / len(ref)


def find_clips(folder: Path) -> list[tuple[Path, Path]]:
    clips = []
    for wav in sorted(folder.glob("*.wav")):
        ref = wav.with_suffix(".txt")
        if ref.exists():
            clips.append((wav, ref))
    return clips


def corpus_wer(pairs: list[tuple[str, str]]) -> float:
    """Total word errors over total reference words (not a mean of clip WERs)."""
    errors = words = 0
    for ref, hyp in pairs:
        n = len(normalize(ref))
        errors += wer(ref, hyp) * n
        words += n
    return errors / words if words else 0.0


def main(argv: list | None = None) -> None:
    from transcribe import make_transcriber, read_wav

    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("clips", type=Path, help="folder with name.wav + name.txt pairs")
    p.add_argument("--model", action="append", required=True, help="nvidia/... (NeMo) or a Hugging Face Parakeet TDT repo; repeat to compare")
    args = p.parse_args(argv)

    clips = find_clips(args.clips)
    if not clips:
        raise SystemExit(f"no name.wav + name.txt pairs in {args.clips}")

    rows = []
    for model_name in args.model:
        model = make_transcriber(model_name)
        results = []
        for wav, ref in clips:
            hyp = model.transcribe(read_wav(str(wav)))
            results.append((ref.read_text(encoding="utf-8"), hyp))
        per_clip = [wer(r, h) for r, h in results]
        rows.append((model_name, corpus_wer(results), per_clip))

    print(f"{'model':45} {'WER':>7}  clips={len(clips)}")
    for name, total, per_clip in rows:
        print(f"{name:45} {total:7.1%}  " + " ".join(f"{w:.0%}" for w in per_clip))


if __name__ == "__main__":
    main()
