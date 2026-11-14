#!/bin/bash
# Builds build/LexiVoice.app (release) and signs it with a stable identity so the
# Accessibility permission survives rebuilds. Set LEXIVOICE_SIGN_ID to override.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP="$ROOT/build/LexiVoice.app"
VERSION="0.1.0"
# Where the app looks for the Python speech server (install_app.sh points this at a stable location).
SERVER_ROOT="${LEXIVOICE_SERVER_ROOT:-$ROOT/server}"

cd "$ROOT/app"
swift build -c release --product LexiVoice
BIN="$(swift build -c release --show-bin-path)/LexiVoice"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/LexiVoice"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>app.lexivoice.LexiVoice</string>
  <key>CFBundleName</key><string>LexiVoice</string>
  <key>CFBundleDisplayName</key><string>LexiVoice</string>
  <key>CFBundleExecutable</key><string>LexiVoice</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$VERSION</string>
  <key>LSMinimumSystemVersion</key><string>15.0</string>
  <key>LSUIElement</key><true/>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSAppleEventsUsageDescription</key><string>LexiVoice does not control other apps.</string>
  <key>LexiVoiceServerRoot</key><string>$SERVER_ROOT</string>
</dict></plist>
PLIST

ID="${LEXIVOICE_SIGN_ID:-$(security find-identity -v -p codesigning 2>/dev/null | awk '/Apple Development|Developer ID Application/ {print $2; exit}')}"
if [[ -n "$ID" ]]; then
  codesign --force --options runtime --timestamp=none --sign "$ID" "$APP"
  echo "Signed with identity ${ID:0:8}…"
else
  codesign --force --sign - "$APP"
  echo "WARNING: ad-hoc signed. macOS will forget the Accessibility permission after every rebuild."
fi
echo "Built $APP"
