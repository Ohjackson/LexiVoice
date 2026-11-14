#!/bin/bash
# Installs LexiVoice as a regular app:
#   1. copies the speech server to ~/Library/Application Support/LexiVoice/server and sets up its Python env
#   2. builds LexiVoice.app pointing at that server and installs it to /Applications (or $LEXIVOICE_APP_DIR)
# Run ./scripts/install.sh once first (Homebrew deps and model download).
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SUPPORT="$HOME/Library/Application Support/LexiVoice"
SERVER="$SUPPORT/server"
DEST_DIR="${LEXIVOICE_APP_DIR:-/Applications}"

echo "==> Installing speech server to $SERVER"
mkdir -p "$SERVER"
rsync -a --delete --exclude .venv --exclude __pycache__ --exclude .pytest_cache "$ROOT/server/" "$SERVER/"
(cd "$SERVER" && { uv sync --frozen --offline 2>/dev/null || uv sync --frozen; })
(cd "$SERVER" && uv run --offline python -c "import lexivoice_server, mlx_audio, kokoro_onnx; print('server env ok')")

echo "==> Building app"
LEXIVOICE_SERVER_ROOT="$SERVER" "$ROOT/scripts/build_app.sh"

echo "==> Installing to $DEST_DIR/LexiVoice.app"
pkill -x LexiVoice 2>/dev/null && sleep 1 || true
rm -rf "$DEST_DIR/LexiVoice.app"
ditto "$ROOT/build/LexiVoice.app" "$DEST_DIR/LexiVoice.app"
codesign --verify --strict "$DEST_DIR/LexiVoice.app" && echo "signature ok"
echo "Installed. Start it with: open \"$DEST_DIR/LexiVoice.app\""
echo "If macOS asks again, enable LexiVoice in System Settings › Privacy & Security › Accessibility."
