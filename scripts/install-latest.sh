#!/bin/bash
# Installs or updates LexiVoice from the latest GitHub release in one line:
#
#   curl -fsSL https://raw.githubusercontent.com/Ohjackson/LexiVoice/main/scripts/install-latest.sh | bash
#
# The release is downloaded with curl. If that fails (for example while the repository is private),
# the GitHub CLI is used instead (`gh auth login` once).
# Files fetched this way carry no quarantine flag, so Gatekeeper does not ask. The app then sets
# itself up on first launch and opens the Accessibility settings page for the one switch to turn on.
#
# Options (environment): LEXIVOICE_DMG=<file> installs a local DMG instead of downloading,
# LEXIVOICE_APP_DIR=<dir> installs somewhere other than /Applications, LEXIVOICE_OPEN=0 does not launch.
set -euo pipefail

main() {
  local repo="${LEXIVOICE_REPO:-Ohjackson/LexiVoice}"
  local dest="${LEXIVOICE_APP_DIR:-/Applications}"
  local dmg="${LEXIVOICE_DMG:-}"
  local tmp; tmp="$(mktemp -d)"
  trap 'hdiutil detach -quiet "'"$tmp"'/mnt" 2>/dev/null || true; rm -rf "'"$tmp"'"' EXIT

  [[ "$(uname -m)" == "arm64" ]] || fail "LexiVoice needs a Mac with Apple Silicon."
  local major; major="$(sw_vers -productVersion | cut -d. -f1)"
  (( major >= 15 )) || fail "LexiVoice needs macOS 15 or later."

  if [[ -z "$dmg" ]]; then
    say "Downloading the latest LexiVoice release"
    local url
    url="$(curl -fsSL "https://api.github.com/repos/$repo/releases/latest" 2>/dev/null \
      | grep -o '"browser_download_url": *"[^"]*LexiVoice-[^"]*\.dmg"' | head -1 | sed 's/.*"\(https[^"]*\)"$/\1/' || true)"
    if [[ -n "$url" ]]; then
      curl -fL --progress-bar -o "$tmp/${url##*/}" "$url"
    else
      command -v gh >/dev/null || fail "Could not reach the release. Install the GitHub CLI (https://cli.github.com), run gh auth login, and try again."
      gh auth status >/dev/null 2>&1 || fail "Could not reach the release. Sign in to GitHub first: gh auth login"
      gh release download -R "$repo" --pattern 'LexiVoice-*.dmg' -D "$tmp"
    fi
    dmg="$(ls "$tmp"/LexiVoice-*.dmg | head -1)"
  fi

  say "Installing to $dest"
  mkdir -p "$tmp/mnt"
  hdiutil attach -quiet -nobrowse -readonly -mountpoint "$tmp/mnt" "$dmg"
  if pgrep -x LexiVoice >/dev/null; then
    osascript -e 'quit app id "app.lexivoice.LexiVoice"' >/dev/null 2>&1 || pkill -x LexiVoice || true
    for _ in 1 2 3 4 5 6 7 8 9 10; do pgrep -x LexiVoice >/dev/null || break; sleep 0.5; done
  fi
  rm -rf "$dest/LexiVoice.app"
  ditto "$tmp/mnt/LexiVoice.app" "$dest/LexiVoice.app"
  xattr -dr com.apple.quarantine "$dest/LexiVoice.app" 2>/dev/null || true
  codesign --verify --strict --deep "$dest/LexiVoice.app" || fail "The app's signature did not verify."

  local version
  version="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$dest/LexiVoice.app/Contents/Info.plist")"
  say "Installed LexiVoice $version"
  if [[ "${LEXIVOICE_OPEN:-1}" == "1" ]]; then
    open "$dest/LexiVoice.app"
    cat <<'EOF'

LexiVoice is starting. Next:
  1. The first launch downloads the voice (about 1 GB, a minute or so); the menu bar shows progress.
  2. System Settings › Accessibility opens by itself: turn on the switch next to LexiVoice.
That's it. The How to Use window explains the rest.
EOF
  fi
}

say() { printf '==> %s\n' "$*"; }
fail() { printf 'Error: %s\n' "$*" >&2; exit 1; }

# Run only after the whole script has arrived through the pipe, and keep commands off its stdin.
main "$@" </dev/null
