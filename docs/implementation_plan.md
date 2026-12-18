# Dictation app implementation plan

Dec 17, 2026 · @David

## Briefing for the coding agent

Build everything that can be built and tested on Ubuntu now, so the Mac work during the in-person visit is only integration and tuning. The product spec is the [Local German dictation app spec](https://claude.ai/artifact/WuwdyjG4D8Yoiy5qQkuS57); export it to `docs/spec.md` in the repo so the agent can read it.

**What runs where**

| Part | Ubuntu (now) | Mac (in person) |
| --- | --- | --- |
| Python harness (Parakeet v3 via NeMo, CUDA) | Build and run | – |
| Text rules (shared JSON) | Build and test | Reused as is |
| `DictationCore` (plain Swift) | Build and `swift test` | Reused as is |
| `DictationApp` (SwiftUI, AVFoundation, FluidAudio) | Write only; compiled by the macOS CI job | Run and test |
| Build, update and CI scripts | Write; CI runs them | Run for real |

**Rules for the agent**

- `DictationCore` imports only Foundation. No AppKit, SwiftUI, AVFoundation, CoreML or FluidAudio.
- Mac-only code lives in `DictationApp`, every file wrapped in `#if os(macOS)`.
- Never log, print or store transcript text or audio, not even in debug builds. Counts and timings are fine.
- All user-facing strings in German, in one strings file.
- Nothing from the spec’s “Out of scope” list. No new dependencies beyond FluidAudio without asking.
- Each phase ends green: `swift test` and `pytest` pass on Linux, the macOS CI job compiles.
- Requires Swift 6 for Linux (swift.org toolchain) and Python 3.11+ with CUDA.

## Phase order

*Diagram: Ubuntu work flows into one Mac visit (phase order · 7 Ubuntu phases + Mac visit)*

P2, P3 and P5 can run in parallel after the scaffold; the harness only needs the text rules and the segmenter.

## Repo layout

One repo, one Swift package with two targets, plus the Python harness beside it.

```
dictation/
├─ Package.swift              # DictationCore (all platforms), DictationApp (macOS)
├─ Sources/
│  ├─ DictationCore/
│  │  ├─ Segmenter.swift        # pause logic, preview ticks, forced splits
│  │  ├─ PostProcessor.swift    # applies text-rules.json
│  │  ├─ Settings.swift         # model, preview rate, launch at login
│  │  ├─ ModelCatalog.swift     # model list, file sizes, download state
│  │  ├─ Updater.swift          # check, build, swap, rollback (via protocols)
│  │  └─ Resources/text-rules.json
│  └─ DictationApp/              # every file #if os(macOS)
│     ├─ App.swift              # MenuBarExtra, menu, state icon
│     ├─ AudioCapture.swift     # AVAudioEngine, 16 kHz mono
│     ├─ FluidTranscriber.swift # FluidAudio Parakeet + Silero VAD
│     ├─ PreviewPanel.swift     # non-activating NSPanel
│     ├─ PasteInserter.swift    # clipboard save, Cmd+V, restore
│     ├─ SetupWindow.swift      # mic + Accessibility guide
│     ├─ SettingsView.swift
│     ├─ UpdateWindow.swift     # progress, copyable failure log
│     └─ de.lproj/Localizable.strings
├─ Tests/DictationCoreTests/
├─ harness/                     # Python, NeMo, CUDA
│  ├─ pyproject.toml
│  ├─ transcribe.py              # wav or mic → text
│  ├─ segmenter_sim.py           # same pause rules as Segmenter.swift
│  ├─ postprocess.py             # reads the same text-rules.json
│  ├─ compare.py                 # WER per model on test clips
│  └─ tests/
├─ scripts/
│  ├─ build-app.sh               # swift build, assemble .app, Info.plist, codesign
│  └─ update.sh                  # fetch tag, build to staging, report log
├─ .github/workflows/ci.yml
└─ docs/spec.md
```

In `Package.swift`, FluidAudio is a dependency of `DictationApp` only, with `condition: .when(platforms: [.macOS])`, so Linux builds and tests never compile it.

## Contracts between core and Mac shell

The core never touches hardware: the Mac shell feeds it audio frames and speech flags and acts on the events it returns. Fix these first; both sides and the Python harness follow them.

**Segmenter (pure state machine, the heart of testing)**

```swift
public struct SegmenterConfig {
    var previewInterval: Double = 0.5   // F15 setting: 0.25, 0.5, 1, 2 s
    var commitSilence: Double = 1.0     // pause that ends a sentence
    var breathPause: Double = 0.3       // pause allowed for a forced split
    var maxUtterance: Double = 14.0     // stay under Parakeet's ~15 s window
    var sampleRate: Int = 16_000
}

public enum SegmenterEvent {
    case preview(samples: [Float])      // re-transcribe for the overlay
    case commit(samples: [Float])       // final pass, then paste
    case forcedSplit(samples: [Float])  // long sentence cut at a breath pause
}

public final class Segmenter {
    public init(config: SegmenterConfig)
    // frame = ~30 ms of audio; isSpeech from the VAD
    public func push(frame: [Float], isSpeech: Bool, at time: Double) -> [SegmenterEvent]
    public func stop() -> [SegmenterEvent]   // flush on toolbar click
}
```

**Transcriber (implemented by FluidAudio on Mac, by a fake in tests)**

```swift
public protocol Transcriber {
    func transcribe(_ samples: [Float]) async throws -> String
}
```

**Post-processor and shared rules**

`text-rules.json`, read by both `PostProcessor.swift` and `postprocess.py`:

```json
{
  "remove_fillers": ["äh", "ähm", "hm", "öhm"],
  "commands": { "neuer absatz": "\n\n" },
  "capitalize_after_paragraph": true,
  "join_space": " "
}
```

A shared fixture file `Tests/fixtures/postprocess-cases.json` (input → expected output) is run by both the Swift and the Python test suites, so the two implementations can’t drift.

**Updater (logic in core, side effects behind protocols)**

```swift
public protocol UpdateSource { func latestPassingTag() async throws -> String? }
public protocol AppBuilder  { func build(tag: String) async -> BuildResult }   // .success(appURL) | .failure(log: String)
public protocol AppInstaller { func install(_ app: URL) throws; func rollback() throws }
```

The core decides when an update may run (never while recording), in what order steps happen, and what log text the failure window shows.

## Phases on Ubuntu

Seven phases, each ending green. Phases 2–4 carry most of the risk and can be fully tested without a Mac.

| Phase | Deliverable | Done when |
| --- | --- | --- |
| P1 Scaffold + CI | Repo layout, `Package.swift` with both targets, empty harness, `ci.yml` with a Linux job (`swift test`, `pytest`) and a macOS job (`swift build -c release`) | Both CI jobs green on an empty skeleton |
| P2 Text rules | `text-rules.json`, `PostProcessor.swift`, `postprocess.py`, shared fixture file with at least 30 cases (fillers, “neuer Absatz”, spacing, capitalisation, umlauts) | Same fixtures pass in Swift and Python |
| P3 Segmenter | `Segmenter.swift` and its Python port `segmenter_sim.py`; shared event fixtures (speech/silence timelines → expected events) | Fixtures pass in both; cases cover short pauses, 1 s commit, 14 s forced split, stop mid-sentence, rate 0.5/1/2 s |
| P4 Harness | `transcribe.py`: Parakeet v3 via NeMo on CUDA + Silero VAD + `segmenter_sim.py` + `postprocess.py`, from a WAV or the mic, printing preview and committed lines live. `compare.py`: WER of v3 vs. Ultra on test clips | Dictating into the Ubuntu mic gives committed German sentences; WER table printed for self-recorded clips |
| P5 Core services | `Settings`, `ModelCatalog` (download state, sizes, paths under Application Support), `Updater` flow with fake `UpdateSource`/`AppBuilder`/`AppInstaller` | Unit tests for: update blocked while recording, failure keeps old app and returns full log, rollback |
| P6 Mac shell (blind) | All `DictationApp` files per the spec: menu bar, audio capture, FluidAudio adapter, preview panel, paste + restore, setup window, settings (incl. German help text for preview rate), update window with “Protokoll kopieren” / “Protokoll speichern…” | macOS CI job compiles; every UI string in `de.lproj` |
| P7 Build scripts | `build-app.sh` (assemble `.app`, `Info.plist` with `LSUIElement`, `NSMicrophoneUsageDescription` in German, fixed bundle ID, `codesign` with a named identity) and `update.sh` (fetch tag, build into staging, write log) | CI runs `build-app.sh` with ad-hoc signing and checks the bundle structure |

**Notes for P4 and P6**

- Self-recorded German test clips only: read out sample report text with typical terms. No real patient material on the Ubuntu machine.
- FluidAudio’s API changes between versions. In P6, pin a version and write the adapter against its current README and sample app, not from memory.

## Mac phase: in-person checklist

One visit should get from a compiled app to his first real dictation; a second visit tunes it.

**Visit 1: set up and first run**

- [ ] Confirm macOS version (assumed up to date) and Swift version (`swift --version`, newest expected); pin the CI runner only if it differs from `macos-latest`
- [ ] Install Command Line Tools; clone the repo; add a read-only token if the repo is private
- [ ] Create the self-signed code-signing certificate; export a `.p12` backup
- [ ] Run `build-app.sh`; allow Keychain access with “Immer erlauben”; time the first build
- [ ] First launch: grant microphone and Accessibility in the setup window
- [ ] First launch downloads Parakeet Ultra (the default, about 630 MB): time the download and the first model load (Neural Engine compile); check the setup window shows the progress
- [ ] Dictate into Word: check preview, paste on pause, clipboard restore, “neuer Absatz”
- [ ] Watch Activity Monitor while dictating with Word and Safari open
- [ ] Rebuild after a trivial change: confirm permissions survive
- [ ] Trigger a broken build on purpose: check the failure window and “Protokoll kopieren”

**Visit 2: tune with him**

- [ ] Pause length before commit (start at 1.0 s)
- [ ] Preview rate default (0.5 s vs. 1 s)
- [ ] Built-in mic noise from typing; headset if needed
- [ ] Does he speak over 14 s without a breath? Decides the v2 joining rule
- [ ] Short German sentences: check none come out as another language
- [ ] Compare Parakeet Ultra (default) with v3 on a few of his own sentences, in the app; on Ubuntu Ultra gave no English on isolated words where v3 did, so confirm the Core ML build behaves the same, and switch the default back only if it does not
- [ ] Set up remote access for later support
