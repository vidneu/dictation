"""Dev harness: WAV file (or mic) -> segmenter -> Parakeet -> post-processor.

Mirrors the app pipeline: VAD flags per frame feed the Segmenter; previews
are re-transcribed for live display, commits go through PostProcessor.

Transcript text is only ever printed to the terminal; nothing is written to
disk. Heavy imports (torch, NeMo, Silero) are lazy so the pipeline can be
tested with fakes.
"""
from __future__ import annotations

import argparse
import sys
import time
import wave
from array import array
from typing import Callable, Iterator, Protocol

from postprocess import PostProcessor, load_rules
from segmenter_sim import Segmenter, SegmenterConfig

SAMPLE_RATE = 16_000
# Silero VAD accepts exactly 512 samples (32 ms) per call at 16 kHz.
FRAME_SAMPLES = 512
DEFAULT_MODEL = "nvidia/parakeet-tdt-0.6b-v3"   # NeMo loader default
CLI_DEFAULT_MODEL = "moondream/parakeet-ultra"   # what the command line uses unless --model is given


class Transcriber(Protocol):
    def transcribe(self, samples: list) -> str: ...


class Vad(Protocol):
    def is_speech(self, frame: list) -> bool: ...


class Pipeline:
    """Feeds frames through VAD and Segmenter and reacts to the events.

    on_preview(text) is called with the raw text of the open utterance;
    on_commit(text, kind) with post-processed text ("" results are skipped).
    """

    def __init__(
        self,
        transcriber: Transcriber,
        vad: Vad,
        config: SegmenterConfig | None = None,
        post: PostProcessor | None = None,
        on_preview: Callable[[str], None] = lambda text: None,
        on_commit: Callable[[str, str], None] = lambda text, kind: None,
    ) -> None:
        self.transcriber = transcriber
        self.vad = vad
        self.segmenter = Segmenter(config or SegmenterConfig())
        self.post = post or PostProcessor(load_rules())
        self.on_preview = on_preview
        self.on_commit = on_commit
        self._clock = 0.0
        self.counts = {"preview": 0, "commit": 0, "forced_split": 0}

    def feed(self, frame: list) -> None:
        at = self._clock
        self._clock += len(frame) / SAMPLE_RATE
        self._handle(self.segmenter.push(frame, self.vad.is_speech(frame), at))

    def stop(self) -> None:
        self._handle(self.segmenter.stop())

    def _handle(self, events: list) -> None:
        for kind, samples in events:
            self.counts[kind] += 1
            text = self.transcriber.transcribe(samples)
            if kind == "preview":
                self.on_preview(text)
            else:
                out = self.post.process(text)
                if out:
                    self.on_commit(out, kind)


def read_wav(path: str) -> list:
    """16 kHz mono 16-bit WAV -> float samples in [-1, 1]. No resampling."""
    with wave.open(path, "rb") as w:
        if (w.getframerate(), w.getnchannels(), w.getsampwidth()) != (SAMPLE_RATE, 1, 2):
            raise SystemExit(
                f"{path}: need 16 kHz, mono, 16-bit WAV "
                f"(got {w.getframerate()} Hz, {w.getnchannels()} ch, {8 * w.getsampwidth()} bit)"
            )
        raw = array("h")
        raw.frombytes(w.readframes(w.getnframes()))
    return [s / 32768.0 for s in raw]


def frames(samples: list, size: int = FRAME_SAMPLES) -> Iterator[list]:
    for i in range(0, len(samples) - size + 1, size):
        yield samples[i:i + size]


def mic_frames(size: int = FRAME_SAMPLES) -> Iterator[list]:
    """Live microphone via ALSA's arecord (16 kHz mono 16-bit), no Python audio library.
    Ends when the iterator is closed or arecord stops (Ctrl+C in the caller)."""
    import subprocess

    proc = subprocess.Popen(
        ["arecord", "-q", "-f", "S16_LE", "-r", str(SAMPLE_RATE), "-c", "1", "-t", "raw"],
        stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
    )
    try:
        assert proc.stdout is not None
        while True:
            raw = proc.stdout.read(size * 2)
            if len(raw) < size * 2:
                return
            ints = array("h")
            ints.frombytes(raw)
            yield [v / 32768.0 for v in ints]
    finally:
        proc.terminate()
        proc.wait()


class NemoTranscriber:
    """Parakeet via NeMo on CUDA. Imports lazily; needs nemo_toolkit[asr]."""

    def __init__(self, model_name: str = DEFAULT_MODEL, device: str = "cuda") -> None:
        import torch
        from nemo.collections.asr.models import ASRModel

        self.model = ASRModel.from_pretrained(model_name).to(device).eval()
        self._torch = torch

    def transcribe(self, samples: list) -> str:
        import numpy as np

        audio = np.asarray(samples, dtype=np.float32)
        with self._torch.inference_mode():
            result = self.model.transcribe([audio], verbose=False)
        hyp = result[0] if isinstance(result, (list, tuple)) else result
        if isinstance(hyp, (list, tuple)):  # some NeMo versions nest by decoder
            hyp = hyp[0]
        return getattr(hyp, "text", hyp)


class HfParakeetTranscriber:
    """Parakeet TDT checkpoints published in Hugging Face format (e.g. moondream/parakeet-ultra),
    run with the transformers library on CUDA. Imports lazily."""

    # Fine-tunes of Parakeet v3 often ship weights only; they share v3's feature extractor and tokenizer.
    PROCESSOR_FALLBACK = "nvidia/parakeet-tdt-0.6b-v3"
    START_TOKEN = 8192
    EOS_TOKEN = 3

    def __init__(self, model_name: str, device: str = "cuda") -> None:
        import torch
        from transformers import AutoProcessor, ParakeetForTDT

        try:
            self.processor = AutoProcessor.from_pretrained(model_name)
        except OSError:
            self.processor = AutoProcessor.from_pretrained(self.PROCESSOR_FALLBACK)
        self.model = ParakeetForTDT.from_pretrained(model_name).to(device).eval()
        self.device = device
        self._torch = torch

    def transcribe(self, samples: list) -> str:
        import numpy as np

        audio = np.asarray(samples, dtype=np.float32)
        inputs = self.processor(audio, sampling_rate=SAMPLE_RATE, return_tensors="pt").to(self.device)
        with self._torch.inference_mode():
            out = self.model.generate(
                **inputs,
                decoder_start_token_id=self.START_TOKEN,   # v3's generation_config.json; the Ultra repo ships none
                eos_token_id=self.EOS_TOKEN,
                pad_token_id=2,
                suppress_tokens=[8193, 8194, 8195, 8196, 8197],
            )
        tokens = out.sequences if hasattr(out, "sequences") else out
        return self.processor.batch_decode(tokens, skip_special_tokens=True)[0].strip()


def make_transcriber(model_name: str):
    """NVIDIA checkpoints load through NeMo, everything else through transformers."""
    if model_name.startswith("nvidia/"):
        return NemoTranscriber(model_name)
    return HfParakeetTranscriber(model_name)


class SileroVad:
    """Silero VAD; same speech/no-speech decision per 512-sample frame."""

    def __init__(self, threshold: float = 0.5) -> None:
        import torch
        from silero_vad import load_silero_vad

        self.model = load_silero_vad()
        self.threshold = threshold
        self._torch = torch

    def is_speech(self, frame: list) -> bool:
        tensor = self._torch.tensor(frame, dtype=self._torch.float32)
        return float(self.model(tensor, SAMPLE_RATE)) >= self.threshold


def main(argv: list | None = None) -> None:
    p = argparse.ArgumentParser(description=__doc__)
    src = p.add_mutually_exclusive_group(required=True)
    src.add_argument("--wav", help="16 kHz mono 16-bit WAV file")
    src.add_argument("--mic", action="store_true", help="live microphone")
    p.add_argument("--model", default=CLI_DEFAULT_MODEL,
                   help="nvidia/... (NeMo) or a Hugging Face Parakeet TDT repo, default moondream/parakeet-ultra; use nvidia/parakeet-tdt-0.6b-v3 for v3")
    p.add_argument("--vad-threshold", type=float, default=0.5)
    p.add_argument("--preview-interval", type=float, default=0.5, choices=[0.5, 1.0, 2.0])
    p.add_argument("--commit-silence", type=float, default=1.0)
    p.add_argument("--min-speech", type=float, default=0.5,
                   help="seconds of speech an utterance needs; shorter ones (clicks, breaths) are dropped")
    args = p.parse_args(argv)

    config = SegmenterConfig(preview_interval=args.preview_interval, commit_silence=args.commit_silence,
                             min_speech=args.min_speech)
    live = sys.stdout.isatty()

    def on_preview(text: str) -> None:
        if live:
            print(f"\r\033[2K… {text}", end="", flush=True)

    def on_commit(text: str, kind: str) -> None:
        if live:
            print("\r\033[2K", end="")
        print(text.replace("\n", "⏎"), flush=True)

    pipe = Pipeline(make_transcriber(args.model), SileroVad(args.vad_threshold), config,
                    on_preview=on_preview, on_commit=on_commit)
    start = time.perf_counter()
    source = mic_frames() if args.mic else frames(read_wav(args.wav))
    try:
        for frame in source:
            pipe.feed(frame)
    except KeyboardInterrupt:
        pass
    pipe.stop()
    print(f"[{pipe.counts['commit']} commits, {pipe.counts['forced_split']} forced splits, "
          f"{pipe.counts['preview']} previews, {time.perf_counter() - start:.1f} s]", file=sys.stderr)


if __name__ == "__main__":
    main()
