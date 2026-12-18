#!/bin/bash
# Builds the release binary and assembles a signed Dictation.app.
#
#   scripts/build-app.sh [version]
#
# Environment:
#   SIGN_IDENTITY  certificate name in the login keychain (default "Dictation Local Signing");
#                  use "-" for an ad-hoc signature (CI only: permissions do not survive rebuilds)
#   OUT_DIR        where the .app is written (default ./build.noindex; the .noindex
#                  suffix keeps Spotlight from listing this copy next to /Applications)
#   BUNDLE_ID      bundle identifier (default de.dictation.app; keep it fixed, macOS ties
#                  microphone and Accessibility permissions to it)
#
# The last line printed is APP_PATH=<path to the .app>.
set -euo pipefail

APP_NAME="Dictation"
BUNDLE_ID="${BUNDLE_ID:-de.dictation.app}"
SIGN_IDENTITY="${SIGN_IDENTITY:-Dictation Local Signing}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT_DIR="${OUT_DIR:-$ROOT/build.noindex}"
VERSION="${1:-}"

if [ -z "$VERSION" ]; then
  VERSION="$(git -C "$ROOT" describe --tags --abbrev=0 2>/dev/null || true)"
  VERSION="${VERSION#v}"
fi
VERSION="${VERSION#v}"
[ -n "$VERSION" ] || VERSION="0.0.0"

cd "$ROOT"
echo "== swift build (release), version $VERSION"
swift build -c release --product "$APP_NAME"
BIN_DIR="$(swift build -c release --show-bin-path)"

APP="$OUT_DIR/$APP_NAME.app"
echo "== assembling $APP"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/$APP_NAME" "$APP/Contents/MacOS/$APP_NAME"

# SwiftPM resource bundles (German strings, text rules, FluidAudio resources).
# The generated Bundle.module accessor looks for them in Contents/Resources.
for bundle in "$BIN_DIR"/*.bundle; do
  [ -e "$bundle" ] && cp -R "$bundle" "$APP/Contents/Resources/"
done

# App icon (drawn by scripts/make-icon.py, committed as .icns).
cp "$ROOT/Resources/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key><string>de</string>
  <key>CFBundleExecutable</key><string>$APP_NAME</string>
  <key>CFBundleIdentifier</key><string>$BUNDLE_ID</string>
  <key>CFBundleName</key><string>$APP_NAME</string>
  <key>CFBundleDisplayName</key><string>$APP_NAME</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$VERSION</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSMicrophoneUsageDescription</key>
  <string>Dictation nutzt das Mikrofon, um Ihre Sprache in Text umzuwandeln. Es wird nichts gespeichert.</string>
</dict>
</plist>
PLIST
plutil -lint "$APP/Contents/Info.plist"

echo "== codesign ($SIGN_IDENTITY)"
codesign --force --deep --sign "$SIGN_IDENTITY" --identifier "$BUNDLE_ID" "$APP"
codesign --verify --deep --strict "$APP"

echo "APP_PATH=$APP"
