#!/bin/bash
# Launch LexiVoice (menu bar app). Extra arguments are passed to the app, e.g. --show-player
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
[[ -d "$ROOT/build/LexiVoice.app" ]] || "$ROOT/scripts/build_app.sh"
pkill -x LexiVoice 2>/dev/null && sleep 1
open "$ROOT/build/LexiVoice.app" --args "$@"
