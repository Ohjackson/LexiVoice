#!/bin/bash
# Development: build (if needed) and launch the app against this checkout's server/.venv.
# Extra arguments are passed to the app, e.g. --show-player
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
[[ -d "$ROOT/build/LexiVoice.app" ]] && /usr/libexec/PlistBuddy -c 'Print LexiVoiceServerRoot' "$ROOT/build/LexiVoice.app/Contents/Info.plist" >/dev/null 2>&1 \
  || "$ROOT/scripts/build_app.sh" --dev
pkill -x LexiVoice 2>/dev/null && sleep 1
open "$ROOT/build/LexiVoice.app" --args "$@"
