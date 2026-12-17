import wave

import pytest

from compare import corpus_wer, normalize, wer
from postprocess import PostProcessor, load_rules
from segmenter_sim import SegmenterConfig
from transcribe import FRAME_SAMPLES, SAMPLE_RATE, Pipeline, frames, read_wav


class FakeVad:
    """Speech where the frame's first sample is non-zero."""
    def is_speech(self, frame):
        return frame[0] != 0.0


class FakeTranscriber:
    def __init__(self):
        self.calls = []

    def transcribe(self, samples):
        self.calls.append(len(samples))
        return "Ähm das ist ein Satz."


def frame(speech):
    return [0.5 if speech else 0.0] * FRAME_SAMPLES


def run(timeline, stop=True, config=None):
    previews, commits = [], []
    t = FakeTranscriber()
    pipe = Pipeline(t, FakeVad(), config or SegmenterConfig(), PostProcessor(load_rules()),
                    on_preview=previews.append, on_commit=lambda text, kind: commits.append((text, kind)))
    for speech, n in timeline:
        for _ in range(n):
            pipe.feed(frame(speech))
    if stop:
        pipe.stop()
    return pipe, t, previews, commits


def test_sentence_is_previewed_then_committed_and_cleaned():
    pipe, t, previews, commits = run([(True, 60), (False, 60)], stop=False)
    assert previews and commits == [("Das ist ein Satz.", "commit")]
    assert pipe.counts["commit"] == 1


def test_two_sentences_get_a_joining_space():
    _, _, _, commits = run([(True, 40), (False, 60), (True, 40), (False, 60)], stop=False)
    assert [c[0] for c in commits] == ["Das ist ein Satz.", " Das ist ein Satz."]


def test_stop_flushes_open_sentence():
    _, _, _, commits = run([(True, 20)])
    assert len(commits) == 1


def test_silence_only_transcribes_nothing():
    _, t, _, commits = run([(False, 100)])
    assert t.calls == [] and commits == []


def test_read_wav_and_frames(tmp_path):
    path = tmp_path / "a.wav"
    with wave.open(str(path), "wb") as w:
        w.setnchannels(1); w.setsampwidth(2); w.setframerate(SAMPLE_RATE)
        w.writeframes(b"\x00\x40" * (FRAME_SAMPLES * 3 + 5))   # 0.5 as int16
    samples = read_wav(str(path))
    assert len(samples) == FRAME_SAMPLES * 3 + 5 and samples[0] == 0.5
    assert len(list(frames(samples))) == 3


def test_read_wav_rejects_wrong_format(tmp_path):
    path = tmp_path / "b.wav"
    with wave.open(str(path), "wb") as w:
        w.setnchannels(2); w.setsampwidth(2); w.setframerate(44100)
        w.writeframes(b"\x00\x00" * 8)
    with pytest.raises(SystemExit):
        read_wav(str(path))


def test_wer_basics():
    assert wer("das ist gut", "Das ist gut.") == 0.0
    assert wer("das ist gut", "das war gut") == pytest.approx(1 / 3)
    assert wer("eins zwei", "eins") == 0.5
    assert wer("", "") == 0.0
    assert normalize("Äh, Größe: 5!") == ["äh", "größe", "5"]


def test_corpus_wer_weights_by_words():
    # 1 error in 2 words + 0 errors in 8 words = 1/10, not the mean of 50 % and 0 %.
    assert corpus_wer([("a b", "a x"), ("c d e f g h i j", "c d e f g h i j")]) == pytest.approx(0.1)


def test_mic_frames_uses_arecord(monkeypatch):
    import io
    import subprocess

    import transcribe

    calls = []

    class FakeProc:
        stdout = io.BytesIO(b"\x00\x40" * (FRAME_SAMPLES * 2 + 3))   # 2 full frames + remainder

        def terminate(self): calls.append("terminate")
        def wait(self): calls.append("wait")

    monkeypatch.setattr(subprocess, "Popen", lambda cmd, **kw: (calls.append(cmd[0]), FakeProc())[1])
    got = list(transcribe.mic_frames())
    assert len(got) == 2 and got[0][0] == 0.5
    assert calls == ["arecord", "terminate", "wait"]
