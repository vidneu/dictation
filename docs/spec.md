# Local German dictation app spec

Dec 17, 2026 · @David

## Overview

A native macOS menu-bar app that turns German speech into text locally with NVIDIA Parakeet TDT 0.6B (Parakeet Ultra by default, v3 as an alternative) and pastes each finished sentence into the active app (mainly Word). One user: the author’s father, writing long medical and psychological reports.

- **Target machine:** MacBook Pro M1 with 32 GB RAM, on the latest macOS it supports (assumed, check on the first visit). Word and Safari must stay responsive while dictating.
- **Privacy:** fully offline after the model download. No audio or text is written to disk.
- **Quality bar:** a personal tool, not a product. Simple and reliable beats polished.
- **Developer setup:** Ubuntu with CUDA as the daily machine; the father’s Mac is the only Mac, reachable in person for the next weeks.
- **Model choice:** Parakeet Ultra (a post-trained Parakeet v3) running on the Apple Neural Engine via FluidAudio, which keeps CPU and GPU free. No re-transcription of edited text.

## Architecture and tech stack

The Mac app is Swift + SwiftUI, a menu-bar-only app (no Dock icon), built with Swift Package Manager or Xcode. Speech recognition runs through [FluidAudio](https://github.com/FluidInference/FluidAudio) with the Core ML builds of Parakeet Ultra (default) and [Parakeet v3](https://huggingface.co/FluidInference/parakeet-tdt-0.6b-v3-coreml) on the Neural Engine.

*Diagram: Each sentence is previewed live and pasted when he pauses (dictation pipeline · 5 stages + live preview)*

The preview re-runs the open sentence every 0.5 s; only the final pass after a pause reaches Word.

| Component | Responsibility | Mac API / library |
| --- | --- | --- |
| Menu-bar controller | Icon, start/stop on click, running state, settings menu | `MenuBarExtra` / `NSStatusItem` |
| Audio capture | Built-in mic, 16 kHz mono float PCM | `AVAudioEngine` |
| Voice activity detection | Splits speech into utterances at pauses, drops silence | Silero VAD (bundled with FluidAudio) |
| Transcriber | Re-transcribes the current utterance about every 0.5 s for the preview; final pass when the pause is detected | FluidAudio `AsrManager`, Parakeet Ultra (default) or v3 |
| Post-processor | Removes fillers (äh, ähm), maps “neuer Absatz” to a paragraph break, fixes spacing | Plain Swift string rules |
| Preview overlay | Floating, non-activating window with the live sentence | `NSPanel` (non-activating, does not steal focus) |
| Text inserter | Pastes the finished sentence at the cursor, then restores the clipboard | `NSPasteboard` + `CGEvent` Cmd+V (needs Accessibility) |
| Model manager | Downloads, lists and selects models | `URLSession`, Application Support folder |
| Updater | Checks for a newer passing tag, builds locally, swaps the app, relaunches; shows a copyable log on failure | git, swift build, codesign |

**Streaming note:** FluidAudio’s true streaming mode (Parakeet EOU) is English-only. Parakeet Ultra and v3 work on chunks of up to about 15 s, so “live” means repeated re-transcription of the open utterance. Utterances longer than about 15 s are cut at the VAD’s next short pause, or with overlapping windows.

## Functional requirements

Version 1 is a single toolbar click to dictate into Word, with a visible preview and nothing stored.

| ID | Requirement | Detail |
| --- | --- | --- |
| F1 | Menu-bar app | Icon only in the menu bar; all UI text in German |
| F2 | Launch at login | On by default, switch in settings (`SMAppService`) |
| F3 | Start / stop | Click the icon to start, click again to stop. No auto-stop on silence |
| F4 | Running indicator | Icon turns red or filled while recording, with a level meter in the overlay; macOS also shows its orange mic dot |
| F5 | Live preview | Floating overlay near the bottom of the screen shows the open sentence, updated at the rate set in F15; never takes keyboard focus |
| F6 | Commit on pause | After about 0.8–1.2 s of silence (tunable), the final text of the utterance is pasted at the cursor |
| F7 | Paste + restore | Save the clipboard, paste, put the old clipboard back after about 300 ms |
| F8 | Punctuation | Automatic from Parakeet; spoken “neuer Absatz” inserts a paragraph break |
| F9 | Filler removal | äh, ähm, hm removed before pasting |
| F10 | Spacing | Adds a space between pasted sentences; capitalises after a paragraph break |
| F11 | Model picker | Parakeet Ultra (default) and Parakeet v3; switching is possible when not recording |
| F12 | No persistence | Audio and text live in memory only; no logs containing transcript text |
| F13 | First-run setup | A German guide window asks for microphone and Accessibility permission, with buttons that open the right System Settings pages |
| F14 | Errors in plain German | e.g. “Kein Mikrofonzugriff”, “Modell wird geladen”, “Einfügen nicht möglich – Bedienungshilfen prüfen” |
| F15 | Preview update rate setting | Setting “Vorschau-Aktualisierung” with 0,25 s, 0,5 s (default), 1 s and 2 s. German help text: “Wie oft der Vorschautext neu berechnet wird. Kürzer: Die Vorschau folgt Ihnen flüssiger, braucht aber mehr Rechenleistung. Länger: schont den Mac, die Vorschau springt etwas mehr. Der eingefügte Text ist in allen Stufen gleich genau.” |

**Acceptance test:** dictate a 5-minute report into Word with natural pauses. Word must stay responsive, no sentence may be lost or duplicated, and the app’s CPU use outside transcription bursts must stay low.

## Model management

Models live in `~/Library/Application Support/<AppName>/Models/`, outside the app bundle, so app updates never delete them.

| Model | Source | Role |
| --- | --- | --- |
| Parakeet TDT 0.6B v3 (Core ML) | [FluidInference/parakeet-tdt-0.6b-v3-coreml](https://huggingface.co/FluidInference/parakeet-tdt-0.6b-v3-coreml) | Alternative |
| Parakeet Ultra (Core ML) | Conversion as shipped by FluidAudio, [moondream/parakeet-ultra](https://huggingface.co/moondream/parakeet-ultra) upstream | Default; upstream reports better results than v3 on German FLEURS, and on Ubuntu it produced no English on isolated short words where v3 did. Confirm the Core ML build on the Mac and switch the default back to v3 only if it behaves worse |
| Silero VAD | Bundled with FluidAudio | Always needed |

- **Auto-download:** on first launch the default model downloads with a progress bar; other models download when picked.
- **Status in the picker:** each model shows “Geladen ✓”, “Nicht geladen – herunterladen” or a progress bar. Disk size is shown next to each.
- **Integrity:** check file sizes or hashes after download; resume or restart if interrupted.
- **Delete:** a “Modell löschen” button frees disk space.
- **Warm-up:** the first Core ML load compiles the model for the Neural Engine and can take noticeably long on an M1. Show “Modell wird vorbereitet” once; later loads use the cache.
- **Preload:** load the selected model at app start, so the first click records immediately.

## Build, signing and updates

Updates are built locally on the father’s Mac, and a GitHub Actions job runs the tests of each version before it is offered. The local build keeps signing simple and avoids Gatekeeper; if it fails, the old app keeps running and the log shows what broke.

**One-time setup (in person)**

- Install Apple’s Command Line Tools (`xcode-select --install`, a few GB). Full Xcode should not be needed; verify on the first build.
- Clone the repo to `~/Library/Application Support/<AppName>/Source`. If the repo is private, store a fine-grained read-only GitHub token in the Keychain.
- Create one self-signed code-signing certificate in his login Keychain (Keychain Access → Certificate Assistant). Every build is signed with it, so microphone and Accessibility permission survive updates. Export a `.p12` backup and keep it safe.
- On the first `codesign` run, the Keychain asks for access; click “Immer erlauben”.
- Apps built on the Mac itself carry no quarantine flag, so Gatekeeper never blocks an update.

**CI compile check**

- For every pushed tag `v*`, GitHub Actions runs the Linux job (`swift test`, `pytest`) and a macOS job (`swift build -c release`). No signing, no release artifacts, no secrets.
- The app only offers tags whose Linux job passed (read via the GitHub check-runs API). The macOS job is informational: its runners are often cancelled for lack of capacity, so a tag does not wait for it.

**Update flow**

1. At launch and every 24 h, the app looks for a newer passing tag. The menu shows “Update verfügbar (1.2.0)”.
2. On click (never while recording): `git fetch`, check out the tag, `swift build -c release` into a staging folder, assemble the `.app` with its `Info.plist`, sign it with the certificate. The build runs at background priority (`taskpolicy -b`) to keep Word responsive.
3. Success: the current app is kept as a backup, the new one goes to `/Applications`, the app relaunches.
4. Failure: the old app keeps running. A window shows “Update fehlgeschlagen – die bisherige Version bleibt aktiv” with the full build log in a scrollable field and three buttons: “Protokoll kopieren” (to clipboard), “Protokoll speichern…” (`.txt` on the Desktop) and “Erneut versuchen”. The log holds only compiler output, never dictated text.
5. In the settings, section “Wartung”, “Vorherige Version → Wiederherstellen …” switches back to the backup (after a confirmation). “Einrichtung öffnen …” is in the same section; the menu itself only has start/stop, status, update state, settings and quit.

**Expected build times (estimates, measure on the first visit)**

| Step | M1, local | GitHub macOS runner |
| --- | --- | --- |
| One-time tool install | Few GB download, once | n/a |
| First build (incl. FluidAudio) | A few minutes | Several minutes per run incl. setup |
| Later update, app code only | About 10–60 s | Several minutes (compile check only) |
| Update after a FluidAudio version bump | Closer to a first build | Same as above |

**Watch:** a macOS update can change the Swift version on his Mac, so a version that built last month may fail. Pin the CI runner’s Xcode/Swift version to match his Mac where possible; the copyable log shows what broke.

## Linux dev harness

A small Python tool on Ubuntu with CUDA for trying models and tuning the text rules, without a Mac. It runs Parakeet v3 through NVIDIA NeMo and Parakeet Ultra (the default) through Hugging Face transformers, so the results carry over closely to the Core ML versions.

- **`transcribe.py`:** a WAV file or the microphone in, text out, with the same VAD and pause rules as the app (Silero VAD, same thresholds).
- **`postprocess.py`:** filler removal and “neuer Absatz” handling as plain rules. Keep the rules in a shared JSON file that the Swift app reads too, so both stay identical.
- **`compare.py`:** runs several models (v3, Ultra, later others) on the same clips and prints word error rate against a reference text.
- **Test clips:** your own voice reading sample reports with typical terms, kept only on your machine. Real patient reports never leave the father’s Mac.
- **What it can’t test:** Neural Engine speed on an M1, the overlay, pasting into Word, permissions. Those need the Mac.

## Risks and Mac pitfalls

The biggest risks are macOS permissions and testing without your own Mac, not the model.

| Risk | Effect | Mitigation |
| --- | --- | --- |
| Permissions reset after an update | Paste silently stops working | Same self-signed certificate and bundle ID for every build; the app detects missing Accessibility (`AXIsProcessTrusted`) and shows the setup window |
| No Mac of your own | Every Mac test needs a visit or remote access | Do Mac work in batches during the next weeks; add remote access later; keep logic testable on Linux |
| Built-in mic picks up typing and room noise | Wrong words, false utterances | VAD threshold tuning; test real dictation posture early; headset as a fallback |
| Parakeet occasionally drops a sentence | Missing text that’s hard to notice | Proof-read reports; log utterance count vs. pasted count (counts only, no text) during testing |
| Utterances over 15 s | Cut or degraded text | Split at short pauses; overlapping windows as fallback |
| Paste lands in the wrong place | Text goes into the wrong window or field | Paste into whatever has focus at commit time; preview overlay never takes focus; brief “eingefügt” flash |
| Clipboard managers or Word timing | Old clipboard restored too early | Configurable delay before restoring |
| First model load on M1 is slow | First dictation appears broken | Preload at launch; show “Modell wird vorbereitet” |
| Auto-language detection | A short sentence comes out as another language | He dictates pure German, so no guard for mixed languages; watch short sentences in testing |
| Swift is new to you | Slower start | Start from FluidAudio’s sample app; keep the app small; native APIs over clever abstractions |

**Linux-native gotchas on the Mac**

- An app needs a bundle (`.app` with `Info.plist`) to get permissions; a bare binary run from a terminal inherits the terminal’s permissions instead.
- `NSMicrophoneUsageDescription` in `Info.plist` is mandatory, or the app crashes on first mic access.
- Permission prompts appear only once. After a “no”, only System Settings can fix it.
- `tccutil reset Accessibility <bundle-id>` resets a stuck permission during testing.
- Files and settings go in `~/Library/Application Support` and `UserDefaults`, not dotfiles.

## Open questions (TBD)

- [x] RAM and macOS version of the father’s M1: 32 GB; macOS assumed up to date (FluidAudio needs macOS 14 or later), confirm on the first visit
- [x] Does he mix English or Latin terms into German dictation? No, pure German. Language detection needs no guarding
- [ ] GitHub repo public or private (private needs a read-only token on his Mac)
- [x] Exact Swift version on his Mac, to pin the CI runner to: newest, installed fresh by David; CI stays on `macos-latest`, check `swift --version` on the first visit
- [ ] Remote access for later support (e.g. Tailscale + SSH)
- [ ] Pause length before commit: start at 1.0 s and tune with him
- [ ] App name and icon

## Out of scope for version 1

- Global keyboard shortcut for start/stop (planned for a later version)
- Custom vocabulary or term boosting (FluidAudio supports it in batch mode only)
- Re-transcription or correction of already pasted text
- Self-correction cleanup with a local language model
- Spoken commands beyond “neuer Absatz”
- Storing audio or building a test set from real dictations
- Other speech engines (Whisper, Voxtral, Apple’s built-in transcriber)
- Ubuntu as a target for the app itself (the Linux side stays a dev harness)

**Version 2 candidate (only if v1 testing shows the problem):** a joining rule for sentences split mid-way. When a long utterance (over about 15 s) is cut at a short breathing pause, Parakeet may end the first part with a full stop and capitalise the next word. The rule would remove that full stop and lowercase the next word when the split came from the length limit, not from a real pause. Nouns stay capitalised, so the rule needs a check before lowercasing.
