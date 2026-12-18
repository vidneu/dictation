"""Pause-based segmenter, the Python port of Sources/DictationCore/Segmenter.swift.

Pure state machine: the caller feeds ~30 ms audio frames with a speech flag
from the VAD and gets back events. Keep this step-for-step identical to the
Swift version; both run Tests/fixtures/segmenter-cases.json.

Rules
- Silence before the first speech frame is dropped.
- While an utterance is open, a preview event is emitted every
  `preview_interval` seconds, on speech frames only.
- After `commit_silence` seconds of silence the utterance is committed
  (trailing silence is not part of the samples).
- A silence of at least `breath_pause` seconds inside an utterance is
  remembered as a possible split point (the latest one wins).
- When the open utterance reaches `max_utterance` seconds it is split at that
  remembered pause (forced_split; the audio after the pause stays open).
  With no such pause it is cut hard at that moment (no overlap).
- stop() commits whatever is open.
- An utterance with less than `min_speech` seconds of actual speech frames
  (a keyboard click, a breath) is dropped, and gets no previews. Utterances
  that continue a forced split are exempt, so no tail words are lost.
"""
from __future__ import annotations

from dataclasses import dataclass


@dataclass
class SegmenterConfig:
    preview_interval: float = 0.5
    commit_silence: float = 1.0
    breath_pause: float = 0.3
    max_utterance: float = 14.0
    sample_rate: int = 16_000
    min_speech: float = 0.5


@dataclass
class _Frame:
    time: float
    samples: list
    is_speech: bool


def _flatten(frames) -> list:
    out: list = []
    for f in frames:
        out.extend(f.samples)
    return out


class Segmenter:
    def __init__(self, config: SegmenterConfig | None = None) -> None:
        self.config = config or SegmenterConfig()
        self._frames: list[_Frame] = []
        self._last_preview = 0.0
        self._silence_start: int | None = None
        self._breath: tuple[int, int] | None = None
        self._speech_seconds = 0.0
        self._exempt = False          # this utterance continues a forced split
        self._pending_exempt = False  # the next utterance continues a hard cut

    def _reset(self) -> None:
        self._frames = []
        self._silence_start = None
        self._breath = None

    def push(self, frame: list, is_speech: bool, at: float) -> list:
        """Returns a list of (kind, samples); kind is preview, commit or forced_split."""
        cfg = self.config
        end = at + len(frame) / cfg.sample_rate

        if not self._frames:
            if not is_speech:
                return []
            self._frames = [_Frame(at, frame, True)]
            self._last_preview = at
            self._silence_start = None
            self._breath = None
            self._speech_seconds = len(frame) / cfg.sample_rate
            self._exempt = self._pending_exempt
            self._pending_exempt = False
            return []

        self._frames.append(_Frame(at, frame, is_speech))
        if is_speech:
            self._speech_seconds += len(frame) / cfg.sample_rate
            self._silence_start = None
        elif self._silence_start is None:
            self._silence_start = len(self._frames) - 1

        if self._silence_start is not None:
            s = self._silence_start
            silence = end - self._frames[s].time
            if silence >= cfg.commit_silence:
                samples = _flatten(self._frames[:s])
                keep = self._exempt or self._speech_seconds >= cfg.min_speech
                self._reset()
                return [("commit", samples)] if keep else []
            if silence >= cfg.breath_pause:
                self._breath = (s, len(self._frames))

        if end - self._frames[0].time >= cfg.max_utterance:
            return self._force_split()

        enough = self._exempt or self._speech_seconds >= cfg.min_speech
        if is_speech and enough and end - self._last_preview >= cfg.preview_interval:
            self._last_preview = end
            return [("preview", _flatten(self._frames))]
        return []

    def _force_split(self) -> list:
        if self._breath is not None:
            start, end = self._breath
            first = _flatten(self._frames[:start])
            self._frames = self._frames[end:]
            self._breath = None
            if not self._frames:
                self._reset()
            else:
                self._exempt = True
                rate = self.config.sample_rate
                self._speech_seconds = sum(len(f.samples) / rate for f in self._frames if f.is_speech)
                i = len(self._frames)
                while i > 0 and not self._frames[i - 1].is_speech:
                    i -= 1
                self._silence_start = None if i == len(self._frames) else i
            return [("forced_split", first)]
        cut = self._silence_start if self._silence_start is not None else len(self._frames)
        samples = _flatten(self._frames[:cut])
        continues = self._silence_start is None   # cut in the middle of speech
        self._reset()
        self._pending_exempt = continues
        return [("forced_split", samples)]

    def stop(self) -> list:
        if not self._frames:
            return []
        cut = self._silence_start if self._silence_start is not None else len(self._frames)
        samples = _flatten(self._frames[:cut])
        keep = self._exempt or self._speech_seconds >= self.config.min_speech
        self._reset()
        self._pending_exempt = False
        return [("commit", samples)] if keep else []
