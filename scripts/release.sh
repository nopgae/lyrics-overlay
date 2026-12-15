#!/bin/bash
# Publishes the release prepared by `OUT_DIR=dist/release-<version> scripts/dmg.sh`:
# dates the CHANGELOG entry, pushes main and tag v<version>, creates the GitHub release with the
# DMG and dist/release-<version>/RELEASE_NOTES.md, then re-downloads the DMG to compare sha256.
#   scripts/release.sh          checks everything and prints what it would do (changes nothing)
#   scripts/release.sh --yes    does it
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
V="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' Resources/Info.plist)"
DIR="dist/release-$V"
DMG="$DIR/Lyrics-Overlay-$V.dmg"
NOTES="$DIR/RELEASE_NOTES.md"
fail() { echo "release: $*" >&2; exit 1; }

[ "$(git branch --show-current)" = main ] || fail "not on main"
[ -z "$(git status --porcelain)" ] || fail "uncommitted changes"
git rev-parse -q --verify "refs/tags/v$V" >/dev/null && fail "tag v$V already exists"
[ -f "$DMG" ] || fail "no $DMG (build it: OUT_DIR=$ROOT/$DIR scripts/dmg.sh)"
[ -f "$NOTES" ] || fail "no $NOTES"
grep -q "^## $V — 초안" CHANGELOG.md || fail "CHANGELOG has no '## $V — 초안' entry"

SHA="$(shasum -a 256 "$DMG" | cut -d' ' -f1)"
grep -q "$SHA" "$NOTES" || fail "$NOTES does not carry the DMG's sha256 $SHA (rebuilt after writing it?)"
# The DMG must hold the app built from these sources: newer commits to code mean a stale DMG.
BUILT_AT="$(stat -f %m "$DMG")"
LAST_CODE="$(git log -1 --format=%ct -- Sources Resources Package.swift scripts/build.sh)"
[ "$LAST_CODE" -le "$BUILT_AT" ] || fail "code changed after the DMG was built; rebuild it and update the notes"

# Nothing private inside: build paths, e-mail, debug-only switches. grep -a, not strings (1.1.0 slipped).
MNT="$(mktemp -d)"
hdiutil attach -nobrowse -readonly -mountpoint "$MNT" "$DMG" >/dev/null
trap 'hdiutil detach "$MNT" >/dev/null 2>&1 || true' EXIT
if LC_ALL=C grep -rlaE "/Users/|@gmail\.com|LYRICS_[A-Z]" "$MNT"; then fail "private strings in the DMG (above)"; fi
APP_V="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$MNT/Lyrics Overlay.app/Contents/Info.plist")"
[ "$APP_V" = "$V" ] || fail "DMG app is $APP_V, not $V"
hdiutil detach "$MNT" >/dev/null
trap - EXIT

echo "Lyrics Overlay $V"
echo "  DMG     $DMG  $(stat -f %z "$DMG") B  sha256 $SHA"
echo "  commit  $(git log -1 --format='%h %s')"
echo "  will: date CHANGELOG ($(date +%F)) + commit, push main, tag v$V + push, gh release create, re-download check"
[ "${1:-}" = --yes ] || { echo "dry run: nothing changed. Run with --yes to publish."; exit 0; }

sed -i '' "s/^## $V — 초안 (미출시)$/## $V — $(date +%F)/" CHANGELOG.md
grep -q "^## $V — $(date +%F)$" CHANGELOG.md || fail "could not date the CHANGELOG entry"
git commit -q -m "Release $V: CHANGELOG date" CHANGELOG.md
git push origin main
git tag -a "v$V" -m "Lyrics Overlay $V"
git push origin "v$V"
gh release create "v$V" "$DMG" --title "Lyrics Overlay $V" --notes-file "$NOTES"

CHECK="$(mktemp -d)"
gh release download "v$V" --pattern "Lyrics-Overlay-$V.dmg" --dir "$CHECK"
[ "$(shasum -a 256 "$CHECK/Lyrics-Overlay-$V.dmg" | cut -d' ' -f1)" = "$SHA" ] || fail "downloaded DMG differs!"
mv "$CHECK" ~/.Trash/ 2>/dev/null || true
echo "published: $(gh release view "v$V" --json url -q .url)"
