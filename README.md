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

## Set up on a Mac (macOS 14 or later, Apple silicon)

The app is built on the Mac it runs on: no Apple developer account, no notarization, no Gatekeeper prompts. The whole setup takes about half an hour, most of it downloads.

### 1. Command Line Tools

```bash
xcode-select --install
```

In the dialog choose **Install**, not "Get Xcode": full Xcode is not needed. Check with `swift --version`.

### 2. Code-signing certificate

Every build is signed with one self-signed certificate. macOS ties the microphone and Accessibility permissions to the app's identity, so with a stable certificate they survive rebuilds and updates; with ad-hoc signing they would be asked for again after every build.

1. Open **Keychain Access**, then in the menu bar choose Keychain Access → Certificate Assistant → **Create a Certificate…**
2. Name: `Dictation Local Signing` (exactly; `scripts/build-app.sh` looks for this name), Identity Type: **Self Signed Root**, Certificate Type: **Code Signing**. Create it in the **login** keychain.
3. Check that it is usable:
   ```bash
   security find-identity -v -p codesigning
   ```
4. Back it up: in Keychain Access, under login → **My Certificates**, right-click the certificate → Export… → format **Personal Information Exchange (.p12)**, with a password. This includes the private key; keep the file off the Mac (password manager, USB stick). After a reset, importing it restores the same identity, so the permissions do not have to be granted again.

On the first build, Keychain asks whether `codesign` may use the key: click **Always Allow** ("Immer erlauben"), otherwise background updates will stall on that prompt.

A different certificate name works too: set `SIGN_IDENTITY="Your Name"` for every build.

### 3. Source checkout

The updater builds from a fixed location, so clone there:

```bash
git clone https://github.com/vidneu/dictation.git ~/Library/"Application Support"/Dictation/Source
```

`~/Library/Application Support/Dictation/` holds everything the app keeps:

| Path | What it is |
| --- | --- |
| `Source/` | This repo; the updater fetches tags and builds here |
| `Models/` | Downloaded speech models |
| `settings.json` | Settings |
| `Staging.noindex/` | Builds of updates before they are installed |
| `Backup.noindex/` | The previous version, for rollback |

Folders ending in `.noindex` are skipped by Spotlight, so only the copy in `/Applications` shows up there.

### 4. First build and install

```bash
cd ~/Library/"Application Support"/Dictation/Source
scripts/build-app.sh
scripts/check-bundle.sh build.noindex/Dictation.app
ditto build.noindex/Dictation.app /Applications/Dictation.app
open /Applications/Dictation.app
```

The first build fetches FluidAudio and takes a few minutes. On first launch the setup window asks for microphone and Accessibility access and downloads the default model (about 630 MB); the first model load compiles it for the Neural Engine, which also takes a moment once. The app lives in the menu bar, not in the Dock.

Run the app from `/Applications`, not from the build folder: an update replaces the app that is running. If an old copy still shows in Spotlight, find and delete it:

```bash
mdfind "kMDItemCFBundleIdentifier == 'de.dictation.app'"
```

## Updates

### How the app updates itself

- At launch and every 24 hours, the app asks GitHub for the newest version tag (`v1.2.3`) whose **`linux`** CI job passed (Swift and Python tests). It reads the public API, so the repo must be public; no token is stored.
- A newer tag shows **"Update verfügbar (x.y.z)"** in the menu. On click, `scripts/update.sh` fetches the tag into `Source/`, builds it at background priority into `Staging.noindex/` and signs it with the certificate. A build never starts while recording.
- On success the current app moves to `Backup.noindex/`, the new one takes its place and the app restarts. **"Vorherige Version wiederherstellen"** in the menu swaps back.
- On failure nothing changes: the old app keeps running and a window shows the full build log with **"Protokoll kopieren"**, **"Protokoll speichern…"** and **"Erneut versuchen"**.

The macOS CI job also compiles and checks every tag, but the updater does not wait for it: GitHub's macOS runners are often cancelled for lack of capacity, and a failed build on the Mac is harmless. There is no "check now" button: quit and reopen the app to check immediately.

### Releasing a version

```bash
git tag -a v0.1.3 -m "v0.1.3"
git push origin main v0.1.3
```

Wait for the `linux` job of the tag to pass (a few minutes), then restart the app on the Mac. The version shown in the app comes from the newest tag at build time (`git describe`), so a manual build on a commit that already has the newest tag will not be offered that tag again; tag after the Mac runs the build you want to update from.

### Using a fork

The updater looks at `vidneu/dictation` (`GitHubUpdateSource` in `Sources/DictationApp/UpdateAdapters.swift`). For your own copy, change `owner` and `repo` there, keep the fork public, and clone your fork in step 3. If you change the bundle identifier (`BUNDLE_ID`), keep it fixed afterwards, since the permissions belong to it.

### If an update fails

- **"Build script not found"**: `Source/` is missing or in the wrong place; clone it again (step 3).
- **Compiler errors**: usually a macOS or Swift update on the Mac; copy the log and fix the code, then tag a new version.
- **Stuck at signing**: the Keychain prompt for `codesign` was not answered with "Always Allow"; run `scripts/build-app.sh` once in Terminal and allow it.
- **The checkout is on an old tag after a failed update**: `git -C ~/Library/"Application Support"/Dictation/Source checkout main` before building by hand.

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
