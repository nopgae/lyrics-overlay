#!/bin/bash
# Builds build/Lyrics-Overlay-<version>.dmg: the app plus an Applications link to drag it onto.
#   SIGN_IDENTITY="..."  passed to build.sh, and also signs the DMG
#   OUT_DIR=...          where the app and DMG go (default build/)
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
export OUT_DIR="${OUT_DIR:-$ROOT/build}"
"$ROOT/scripts/build.sh" >/dev/null

VERSION="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$ROOT/Resources/Info.plist")"
DMG="$OUT_DIR/Lyrics-Overlay-$VERSION.dmg"
STAGE="$OUT_DIR/dmg"

rm -rf "$STAGE"
mkdir -p "$STAGE"
cp -R "$OUT_DIR/Lyrics Overlay.app" "$STAGE/"
ln -s /Applications "$STAGE/Applications"
hdiutil create -volname "Lyrics Overlay" -srcfolder "$STAGE" -format UDZO -ov "$DMG" >/dev/null
rm -rf "$STAGE"

if [ -n "${SIGN_IDENTITY:-}" ]; then
    codesign --force --sign "$SIGN_IDENTITY" "$DMG"
fi
echo "$DMG"
