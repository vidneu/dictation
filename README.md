# Dictation

A macOS menu-bar app for German dictation. Speech recognition runs entirely on the Mac (NVIDIA Parakeet TDT 0.6B through [FluidAudio](https://github.com/FluidInference/FluidAudio) on the Neural Engine). Each finished sentence is pasted into the app you are typing in, with a live preview while you speak.

- **Private:** fully offline after the one-time model download. Audio and text are never written to disk or logged.
- **Models:** Parakeet Ultra (default) and Parakeet v3, switchable in the settings.
- **Text rules:** filler words (äh, ähm) are removed and "neuer Absatz" inserts a paragraph break.
- **German interface:** every user-facing string is German and lives in one strings file.

The product spec is in [`docs/spec.md`](docs/spec.md) and the build plan in [`docs/implementation_plan.md`](docs/implementation_plan.md).

## Layout

| Path | What it is |
| --- | --- |
| `Sources/DictationCore` | Platform-independent logic: segmenter (pause detection), text post-processing, settings, model catalog, updater. Imports only Foundation, so it builds and tests on Linux. |
| `Sources/DictationApp` | The macOS shell: audio capture, preview panel, pasting, model download and loading, settings and setup windows. Every file is wrapped in `#if os(macOS)`. |
| `Sources/Dictation` | The executable entry point. |
| `Tests/` | Swift tests. `Tests/fixtures/*.json` are shared with the Python harness so both implementations behave identically. |
| `harness/` | Linux/CUDA tool for trying models and tuning the rules without a Mac. |
| `scripts/` | `build-app.sh`, `check-bundle.sh`, `update.sh`, `make-icon.py` (draws `Resources/AppIcon.icns`). |

## Build the app (macOS 14 or later, Apple silicon)

Install the Xcode Command Line Tools, then create a self-signed code-signing certificate named **Dictation Local Signing** in the login keychain. A stable certificate keeps the microphone and Accessibility permissions across rebuilds.

```bash
scripts/build-app.sh
ditto build.noindex/Dictation.app /Applications/Dictation.app
open /Applications/Dictation.app
```

On first launch the setup window asks for microphone and Accessibility access and downloads the default model (about 630 MB). Settings are saved in `~/Library/Application Support/Dictation`.

`scripts/check-bundle.sh build.noindex/Dictation.app` verifies the bundle (resources, `Info.plist`, signature). The app can also update itself by building a newer tag locally; the old version stays available for rollback.

## Tests

```bash
swift test                              # DictationCore, works on Linux and macOS
cd harness && python -m pytest          # Python mirror of the core logic
```

CI (`.github/workflows/ci.yml`) runs both on Linux and, on macOS, compiles the whole app and checks the bundle.

## Linux harness

`harness/` runs the same pause detection and text rules as the app on a CUDA machine, with Parakeet v3 (NeMo) or Parakeet Ultra (Hugging Face transformers).

```bash
cd harness
python -m venv .venv && .venv/bin/pip install -e '.[dev,models]'   # install a CUDA build of torch first
.venv/bin/python transcribe.py --wav clips/example.wav              # a 16 kHz mono 16-bit WAV
.venv/bin/python transcribe.py --mic                                # live microphone
.venv/bin/python transcribe.py --mic --model nvidia/parakeet-tdt-0.6b-v3
.venv/bin/python record_clip.py clips/name                          # record a clip with its reference text
.venv/bin/python compare.py clips --model nvidia/parakeet-tdt-0.6b-v3 --model moondream/parakeet-ultra
```

Ultra needs `transformers` in the environment. Recognized text is printed in the terminal only and never stored; your own clips stay in the git-ignored `harness/clips/`.

## Licence of the models

Parakeet v3 and Parakeet Ultra are both CC-BY-4.0.
