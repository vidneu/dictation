#!/bin/bash
# Checks the structure of an assembled app bundle.
#   scripts/check-bundle.sh path/to/Dictation.app
set -euo pipefail

APP="${1:?usage: check-bundle.sh path/to/Dictation.app}"
PLIST="$APP/Contents/Info.plist"
fail() { echo "bundle check failed: $1" >&2; exit 1; }

[ -x "$APP/Contents/MacOS/Dictation" ] || fail "missing executable Contents/MacOS/Dictation"
[ -f "$PLIST" ] || fail "missing Info.plist"
plutil -lint "$PLIST" >/dev/null || fail "Info.plist is not valid"

read_key() { /usr/libexec/PlistBuddy -c "Print :$1" "$PLIST" 2>/dev/null || true; }
[ "$(read_key LSUIElement)" = "true" ] || fail "LSUIElement must be true (menu-bar app)"
[ "$(read_key CFBundleIdentifier)" = "de.dictation.app" ] || fail "unexpected bundle identifier"
[ -n "$(read_key NSMicrophoneUsageDescription)" ] || fail "NSMicrophoneUsageDescription is empty"
[ -n "$(read_key CFBundleShortVersionString)" ] || fail "missing CFBundleShortVersionString"

[ "$(read_key CFBundleIconFile)" = "AppIcon" ] || fail "CFBundleIconFile must be AppIcon"
[ -s "$APP/Contents/Resources/AppIcon.icns" ] || fail "missing Contents/Resources/AppIcon.icns"

for bundle in Dictation_DictationCore.bundle Dictation_DictationApp.bundle; do
  [ -d "$APP/Contents/Resources/$bundle" ] || fail "missing resource bundle $bundle"
done
[ -n "$(find "$APP/Contents/Resources/Dictation_DictationCore.bundle" -name text-rules.json)" ] \
  || fail "text-rules.json is not in the core resource bundle"
[ -n "$(find "$APP/Contents/Resources/Dictation_DictationApp.bundle" -path '*de.lproj/Localizable.strings')" ] \
  || fail "German Localizable.strings is not in the app resource bundle"

codesign --verify --deep --strict "$APP" || fail "code signature is not valid"
echo "bundle OK: $APP"
