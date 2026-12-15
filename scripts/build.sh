#!/bin/bash
# Builds build/Lyrics Overlay.app.
#   CONFIG=debug|release (default release)
#   OUT_DIR=...          where the app goes (default build/), e.g. to leave a running copy alone
#   SIGN_IDENTITY="..."  stable signing identity; without one the app is ad-hoc signed and
#                        macOS asks for Automation (Apple Events) permission again after every rebuild.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
CONFIG="${CONFIG:-release}"
OUT_DIR="${OUT_DIR:-$ROOT/build}"
APP="$OUT_DIR/Lyrics Overlay.app"

swift build --package-path "$ROOT" -c "$CONFIG"
BIN_DIR="$(swift build --package-path "$ROOT" -c "$CONFIG" --show-bin-path)"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/LyricsOverlay" "$APP/Contents/MacOS/LyricsOverlay"
cp "$ROOT/Resources/Info.plist" "$APP/Contents/Info.plist"
cp "$ROOT/Resources/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
mkdir -p "$APP/Contents/Frameworks"
cp "$BIN_DIR/libNowPlayingHelper.dylib" "$APP/Contents/Frameworks/"
if [ "$CONFIG" = release ]; then
    # Debug notes in the binaries name this machine's build folders (/Users/<name>/...).
    strip -S -x "$APP/Contents/MacOS/LyricsOverlay" "$APP/Contents/Frameworks/libNowPlayingHelper.dylib"
fi
codesign --force --sign "${SIGN_IDENTITY:--}" "$APP/Contents/Frameworks/libNowPlayingHelper.dylib"

codesign --force --options runtime \
    --entitlements "$ROOT/Resources/LyricsOverlay.entitlements" \
    --sign "${SIGN_IDENTITY:--}" "$APP"
echo "$APP"
