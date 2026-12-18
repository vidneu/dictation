# Linux version: plan

Dec 18, 2026 · draft

Target: Ubuntu 24.04, GNOME 46 on Wayland (Ubuntu's default session). X11 sessions and other desktops are out of scope for version 1. The behaviour stays as in `docs/spec.md`: click to dictate, live preview, each finished sentence inserted at the cursor, nothing written to disk, German UI.

## Where the app stands

| Part | Lines | Linux status |
| --- | --- | --- |
| `DictationCore`: segmenter, post-processor, settings, model catalog, updater state machine | ~800 | Builds and tests on Linux today (Foundation only) |
| `harness/`: Python mirror of segmenter and post-processor, Parakeet via NeMo / transformers, mic input | ~600 | Runs on Ubuntu with CUDA; shares `Tests/fixtures/*.json` and `text-rules.json` with Swift |
| `DictationApp`: everything the user touches | ~1400 | macOS only. Every file needs a Linux counterpart |

What each macOS piece maps to:

| macOS piece | API used | Linux counterpart | Difficulty |
| --- | --- | --- | --- |
| Menu-bar icon and menu (`App.swift`) | `MenuBarExtra` | Panel indicator from a GNOME Shell extension | Medium |
| Speech recognition (`FluidTranscriber`, `ModelStore`) | FluidAudio, Core ML, Neural Engine | ONNX Runtime through sherpa-onnx (CPU int8, CUDA optional) | Medium, one open question (Ultra) |
| Silero VAD | bundled in FluidAudio | Silero VAD ONNX (sherpa-onnx ships it) | Easy |
| Audio capture (`AudioCapture`) | `AVAudioEngine` | PipeWire through PortAudio (`sounddevice`) | Easy |
| Preview overlay (`PreviewPanel`) | non-activating `NSPanel` | Drawn by the Shell extension | **Hard without the extension** |
| Paste and restore (`PasteInserter`) | `NSPasteboard`, `CGEvent` Cmd+V, Accessibility | Clipboard plus Ctrl+V from the Shell extension | **Hard without the extension** |
| Permissions setup (`SetupWindow`) | TCC: microphone, Accessibility | No TCC; setup checks that the extension is enabled and a mic exists | Easy |
| Settings window (`SettingsView`) | SwiftUI | GTK4 + libadwaita preferences window | Medium |
| Launch at login | `SMAppService` | systemd user service (restarts on crash) | Easy |
| Paths (`AppPaths`) | `~/Library/Application Support` | `~/.config/dictation/settings.json`, `~/.local/share/dictation/{models,source,backup}` | Easy |
| Updater (`UpdateAdapters`, `update.sh`) | git + swift build + codesign, `/Applications` | git tag + venv install + extension copy; same "only passing tags" rule | Medium |
| Strings (`de.lproj/Localizable.strings`, 76 lines) | `NSLocalizedString` | Same keys, loaded by the daemon; generate from one source | Easy |

## The one hard constraint: GNOME on Wayland

Wayland deliberately stops a normal app from doing three things this app needs:

1. **Typing into another app.** There is no `CGEvent` equivalent; a background client cannot send key events or set the clipboard without focus.
2. **A floating window that never takes focus.** A GTK window is placed by Mutter and gets focus when shown; there is no "non-activating panel" and GNOME has no layer-shell protocol.
3. **A tray icon.** GNOME has none by default (Ubuntu's built-in AppIndicator extension helps here only).

Options considered:

| Approach | Insert text | Overlay | Indicator | Verdict |
| --- | --- | --- | --- | --- |
| **GNOME Shell extension + background daemon** | Clutter virtual keyboard (Ctrl+V or keysyms) and `St.Clipboard`, inside the compositor, no prompts | St widget in the Shell's chrome, never focused | Panel button | **Recommended** |
| Portals only (RemoteDesktop portal + AppIndicator + GTK window) | Keys through the RemoteDesktop portal; a consent dialog, persistence uncertain on GNOME 46 | No clean way; the window steals focus | AppIndicator works on Ubuntu | Overlay unsolved |
| `ydotool` / uinput | Works, needs a root daemon or udev rule on `/dev/uinput` | Unsolved | Unsolved | Fallback only |
| IBus input-method engine | Commits text directly, no clipboard | IBus candidate window, limited | No | Interesting later; the user must switch to its input source |

**Decision:** a small GNOME Shell extension for the three desktop-side jobs, and a daemon for everything else. They talk over D-Bus on the session bus. The extension stays thin (UI and input only, no audio or text logic), because on Wayland an extension update only takes effect after logging out and back in.

## Architecture

```
GNOME Shell extension (GJS, ESM, GNOME 46)          dictation daemon (Python, systemd --user)
 ├─ panel icon + menu (start/stop, status,          ├─ audio: PipeWire via sounddevice, 16 kHz mono
 │   update, settings, quit)          ◀── D-Bus ──▶ ├─ VAD: Silero (ONNX)
 ├─ preview overlay (text, level meter,             ├─ segmenter + post-processor (harness code, fixture-tested)
 │   "eingefügt" flash)                             ├─ ASR: sherpa-onnx, Parakeet v3 / Ultra
 └─ insert: save clipboard, set text, Ctrl+V,       ├─ model download, settings, updater
     restore after the delay                        └─ GTK4/libadwaita windows: setup, settings, update log
```

D-Bus interface `de.dictation.App` (daemon side): methods `Toggle`, `ShowSettings`, `ShowSetup`, `StartUpdate`, `Rollback`, `Quit`; properties `RunState`, `StatusText`, `UpdateState`; signals `Preview(text)`, `Level(value)`, `Commit(text)`. The extension calls `InsertDone(ok)` back so pasted counts stay correct. Transcript text crosses the session bus only in these signals; nothing is logged (`dbus-monitor` could see it, which is the same trust level as the user's own session).

Start/stop also gets a keyboard shortcut for free: a GNOME custom shortcut running `gdbus call ... Toggle`, or a keybinding registered by the extension.

### Why Python for the daemon

The harness already has the segmenter and post-processor in Python, tested against the same fixtures as Swift. Python has sherpa-onnx, sounddevice, PyGObject (GTK4, libadwaita, Gio D-Bus) and all of it ships as wheels or Ubuntu packages. Swift on Linux has no UI toolkit worth using and would need hand-written C bindings for PipeWire, D-Bus and ONNX.

The cost: the updater state machine (`Updater.swift`, 164 lines plus tests) is rewritten in Python, and the shared fixtures become the contract that keeps three implementations (Swift core, Python core) in step. Add fixtures for the updater's version ordering too.

### Speech recognition

- **sherpa-onnx** runs NeMo transducer models, Parakeet TDT 0.6B v3 among them, with a prebuilt int8 ONNX export, and ships Silero VAD. CPU int8 keeps the user's GPU free and avoids torch and CUDA (several GB) as dependencies; the CUDA build of onnxruntime is an optional extra.
- **Open question: Parakeet Ultra.** There is no ONNX export that I know of. It is a post-trained v3, so the NeMo ONNX export should apply. Phase 0 checks this; if it fails, Linux ships with v3 as the default.
- **CPU cost:** the preview re-transcribes the open sentence (up to about 15 s of audio) at the preview rate. Measure the real-time factor on the target CPU in phase 0; if it is too heavy, default the Linux preview rate to 1 s.
- FluidAudio's 0.3 s minimum and 4096-sample chunks don't apply; the harness already uses Silero's 512-sample frames.

### Text insertion details

- Default: clipboard + Ctrl+V, same as the Mac, so umlauts, „quotes“ and dashes always arrive intact. Restore the previous clipboard after `restoreDelay`, unless something else wrote to it meanwhile. `St.Clipboard` restores text reliably; other content types (images) need checking in phase 0.
- Terminals paste with Ctrl+Shift+V. The extension knows the focused window's class and can switch shortcuts for known terminals.
- No Word on Linux: test with LibreOffice Writer, Firefox, a GTK text field, a Qt app and an Electron app (each handles virtual keys differently).
- Alternative without the clipboard: type keysyms through the virtual keyboard. Characters not in the current layout are the risk; keep it as a setting if the clipboard path causes trouble.

## Phases

**Phase 0: spikes (about 2 days).** Answers the open questions before code is written.
- Parakeet Ultra exported to ONNX; v3 and Ultra through sherpa-onnx compared with `compare.py` against the NeMo results (WER should match within noise).
- CPU real-time factor for a 15 s clip, int8, on the target machine.
- A 30-line Shell extension that pastes a fixed string into LibreOffice, Firefox and a terminal, and shows an unfocused label at the bottom of the screen.

**Phase 1: daemon core (about 3 days).**
- Restructure `harness/` into a package: `dictation_linux/` (production code) next to the dev tools, both sharing segmenter, post-processor and rules.
- sherpa-onnx transcriber and VAD behind the existing `Transcriber` / `Vad` protocols; `transcribe.py --engine onnx` to use them from the terminal.
- Model store: download with progress and resume, size checks, delete; catalog from `Sources/DictationCore/Resources/models.json` with ONNX entries added.
- Settings in `~/.config/dictation/settings.json`, same format and forgiving decoding as `Settings.swift` (add fixtures).

**Phase 2: Shell extension + D-Bus (about 3 days).**
- Extension (`extension/dictation@…/`): indicator, menu, overlay with fixed three-line box and bottom-pinned text, insert with clipboard restore.
- Daemon D-Bus service; the extension shows "Dienst läuft nicht" when the daemon is missing.
- Recording state on the icon; GNOME shows its own mic indicator while PipeWire capture runs.

**Phase 3: windows and German strings (about 2 days).**
- libadwaita setup window: extension enabled? microphone present? model downloaded? Buttons open the Extensions app and GNOME Settings → Sound.
- Settings window with the same settings, labels and help texts (`settings.<key>.label/.help`), Linux wording where the Mac text names the Mac.
- Move strings to one source (e.g. `strings/de.json`) and generate `Localizable.strings` from it, so both apps stay identical.

**Phase 4: install, autostart, updates (about 2–3 days).**
- `scripts/install-linux.sh`: apt packages (`python3-gi`, `gir1.2-adw-1`, `libportaudio2`), venv under `~/.local/share/dictation/venv`, extension copy, systemd user unit, `.desktop` file and icon.
- Updater: same rule (newest tag whose `linux` job passed), build = `git checkout` + `pip install` into a fresh venv, swap venv directories, keep the old one as backup; restart the systemd unit. If the extension changed, say "Bitte ab- und wieder anmelden". Same failure window with copyable log.
- Launch at login = `systemctl --user enable/disable`.

**Phase 5: CI and acceptance (about 1–2 days).**
- CI: pytest for the daemon package (fakes for audio, ASR and D-Bus); `gnome-extensions pack` and an ESLint pass for the extension. The `linux` job keeps gating Mac updates; a new `linux-app` job gates Linux updates.
- Acceptance test from the spec, with LibreOffice Writer in place of Word: 5 minutes of dictation, no sentence lost or doubled, desktop stays responsive, daemon CPU low between bursts.

Total: about two to three weeks of focused work, most of the risk in phase 0.

## Not covered by version 1

- X11 sessions (would need `xdotool` and an override-redirect overlay), KDE and other desktops (portals plus a layer-shell overlay).
- Flatpak or Snap: a sandboxed app cannot install a Shell extension, so it would still need a separate extension package.
- Other distributions. Nothing is Ubuntu-specific apart from the apt package names.

## Decisions for you

1. **Who uses the Linux version?** You on your CUDA laptop, or someone with a CPU-only machine? This picks CPU int8 or CUDA as the default.
2. **Is a Shell extension acceptable?** It is the only clean way to get the overlay and insertion on GNOME Wayland, at the cost of a re-login after extension updates and a port with each new GNOME version.
3. **Python daemon or Swift?** Python is recommended above; Swift would keep a single core but needs a lot of C glue.
