#!/bin/bash
# Builds the self-contained app and wraps it in dist/LexiVoice-<version>.dmg
# (the app plus an Applications shortcut, so installing is a drag).
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
"$ROOT/scripts/build_app.sh"
APP="$ROOT/build/LexiVoice.app"
VERSION="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$APP/Contents/Info.plist")"
DMG="$ROOT/dist/LexiVoice-$VERSION.dmg"

STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT
ditto "$APP" "$STAGE/LexiVoice.app"
ln -s /Applications "$STAGE/Applications"

mkdir -p "$ROOT/dist"
rm -f "$DMG"
hdiutil create -quiet -volname "LexiVoice $VERSION" -srcfolder "$STAGE" -fs APFS -format UDZO "$DMG"
ID="${LEXIVOICE_SIGN_ID:-$(security find-identity -v -p codesigning 2>/dev/null | awk '/Developer ID Application|Apple Development/ {print $2; exit}')}"
[[ -n "$ID" ]] && codesign --force --timestamp=none --sign "$ID" "$DMG"
hdiutil verify -quiet "$DMG"
echo "Packaged $DMG ($(du -h "$DMG" | cut -f1))"
shasum -a 256 "$DMG"
