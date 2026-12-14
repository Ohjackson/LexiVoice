#!/bin/bash
# Builds build/LexiVoice.app (release) and signs it with a stable identity so the
# Accessibility permission survives rebuilds. Set LEXIVOICE_SIGN_ID to override.
#
#   build_app.sh          self-contained app: the speech server source and uv are bundled; on first
#                         launch the app installs Python + packages and downloads the voices itself.
#   build_app.sh --dev    development build that runs the server straight from this checkout (server/.venv).
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP="$ROOT/build/LexiVoice.app"
VERSION="0.3.0"
DEV=0; [[ "${1:-}" == "--dev" ]] && DEV=1

UV="$(command -v uv || true)"
if [[ $DEV == 0 ]]; then
  [[ -n "$UV" ]] || { echo "uv is needed to bundle the app: https://docs.astral.sh/uv/"; exit 1; }
  UV="$(realpath "$UV")"
fi

cd "$ROOT/app"
swift build -c release --product LexiVoice
BIN="$(swift build -c release --show-bin-path)/LexiVoice"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/LexiVoice"
cp "$ROOT/assets/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"

# Safari extension (right-click: save to Pickle, listen, dictionary). Safari finds it inside the app.
APPEX="$APP/Contents/PlugIns/LexiVoiceSafari.appex"
mkdir -p "$APPEX/Contents/MacOS" "$APPEX/Contents/Resources/images"
swiftc -O -parse-as-library -module-name LexiVoiceSafari -target arm64-apple-macos15.0 \
  -Xlinker -e -Xlinker _NSExtensionMain \
  "$ROOT/safari/Handler/"*.swift -o "$APPEX/Contents/MacOS/LexiVoiceSafari"
rsync -a "$ROOT/safari/Resources/" "$APPEX/Contents/Resources/"
for size in 48 96 128; do
  sips -z $size $size "$ROOT/assets/icon.png" --out "$APPEX/Contents/Resources/images/icon-$size.png" >/dev/null
done
cat > "$APPEX/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>app.lexivoice.LexiVoice.Safari</string>
  <key>CFBundleName</key><string>LexiVoiceSafari</string>
  <key>CFBundleDisplayName</key><string>LexiVoice</string>
  <key>CFBundleExecutable</key><string>LexiVoiceSafari</string>
  <key>CFBundlePackageType</key><string>XPC!</string>
  <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$VERSION</string>
  <key>LSMinimumSystemVersion</key><string>15.0</string>
  <key>NSExtension</key><dict>
    <key>NSExtensionPointIdentifier</key><string>com.apple.Safari.web-extension</string>
    <key>NSExtensionPrincipalClass</key><string>LexiVoiceSafari.SafariWebExtensionHandler</string>
  </dict>
</dict></plist>
PLIST

DEV_KEY=""
if [[ $DEV == 1 ]]; then
  DEV_KEY="<key>LexiVoiceServerRoot</key><string>$ROOT/server</string>"
else
  # Server source only: no virtualenv, tests or caches (the app builds its own environment).
  rsync -a --exclude .venv --exclude tests --exclude __pycache__ --exclude .pytest_cache --exclude '*.pyc' \
    "$ROOT/server/" "$APP/Contents/Resources/server/"
  mkdir -p "$APP/Contents/Resources/bin"
  cp "$UV" "$APP/Contents/Resources/bin/uv"
fi

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>app.lexivoice.LexiVoice</string>
  <key>CFBundleName</key><string>LexiVoice</string>
  <key>CFBundleDisplayName</key><string>LexiVoice</string>
  <key>CFBundleExecutable</key><string>LexiVoice</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$VERSION</string>
  <key>LSMinimumSystemVersion</key><string>15.0</string>
  <key>LSArchitecturePriority</key><array><string>arm64</string></array>
  <key>LSUIElement</key><true/>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSAppleEventsUsageDescription</key><string>LexiVoice does not control other apps.</string>
  <key>CFBundleURLTypes</key><array><dict>
    <key>CFBundleURLName</key><string>app.lexivoice.LexiVoice.speak</string>
    <key>CFBundleURLSchemes</key><array><string>lexivoice</string></array>
  </dict></array>
  $DEV_KEY
</dict></plist>
PLIST

ID="${LEXIVOICE_SIGN_ID:-$(security find-identity -v -p codesigning 2>/dev/null | awk '/Developer ID Application|Apple Development/ {print $2; exit}')}"
if [[ -n "$ID" ]]; then
  # Nested code first, then the bundle.
  [[ -f "$APP/Contents/Resources/bin/uv" ]] && codesign --force --options runtime --timestamp=none --sign "$ID" "$APP/Contents/Resources/bin/uv"
  codesign --force --options runtime --timestamp=none --entitlements "$ROOT/safari/LexiVoiceSafari.entitlements" --sign "$ID" "$APPEX"
  codesign --force --options runtime --timestamp=none --sign "$ID" "$APP"
  echo "Signed with identity ${ID:0:8}…"
else
  [[ -f "$APP/Contents/Resources/bin/uv" ]] && codesign --force --sign - "$APP/Contents/Resources/bin/uv"
  codesign --force --entitlements "$ROOT/safari/LexiVoiceSafari.entitlements" --sign - "$APPEX"
  codesign --force --sign - "$APP"
  echo "WARNING: ad-hoc signed. macOS will forget the Accessibility permission after every rebuild."
fi
codesign --verify --strict --deep "$APP"
echo "Built $APP ($([[ $DEV == 1 ]] && echo development || echo self-contained), $(du -sh "$APP" | cut -f1))"
