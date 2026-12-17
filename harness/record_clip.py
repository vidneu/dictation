"""Record a German test clip for compare.py.

Usage: python record_clip.py clips/bericht1
Type (or paste) the reference text you will read, press Enter to start
recording, read it aloud, press Enter again to stop. Writes name.wav
(16 kHz mono 16-bit) and name.txt next to each other. The clips folder is
git-ignored and stays on this machine.
"""
from __future__ import annotations

import signal
import subprocess
import sys
from pathlib import Path


def main(argv: list | None = None) -> None:
    args = sys.argv[1:] if argv is None else argv
    if len(args) != 1:
        raise SystemExit(__doc__)
    base = Path(args[0])
    base.parent.mkdir(parents=True, exist_ok=True)
    if base.with_suffix(".wav").exists():
        raise SystemExit(f"{base.with_suffix('.wav')} exists; pick another name")

    print("Referenztext eingeben (eine Zeile, Enter zum Bestätigen):")
    reference = input("> ").strip()
    if not reference:
        raise SystemExit("empty reference text")

    input("Enter drücken, um die Aufnahme zu starten …")
    proc = subprocess.Popen(
        ["arecord", "-q", "-f", "S16_LE", "-r", "16000", "-c", "1", "-t", "wav", str(base.with_suffix(".wav"))]
    )
    try:
        input("Aufnahme läuft – Enter drücken, um zu stoppen.")
    finally:
        proc.send_signal(signal.SIGINT)   # lets arecord finalise the WAV header
        proc.wait()
    base.with_suffix(".txt").write_text(reference + "\n", encoding="utf-8")
    print(f"gespeichert: {base.with_suffix('.wav')} + {base.with_suffix('.txt')}")


if __name__ == "__main__":
    main()
