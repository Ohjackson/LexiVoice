#!/bin/bash
# LexiVoice installer for Apple Silicon macOS. Needs internet once; afterwards everything runs offline.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
ALL=""; [[ "${1:-}" == "--all-engines" ]] && ALL="--all"

[[ "$(uname -m)" == "arm64" ]] || { echo "LexiVoice requires Apple Silicon (arm64)."; exit 1; }
command -v xcrun >/dev/null || { echo "Install Xcode or the Command Line Tools first: xcode-select --install"; exit 1; }
command -v brew >/dev/null || { echo "Homebrew is required: https://brew.sh"; exit 1; }

echo "==> Homebrew packages (uv, espeak-ng)"
brew list uv >/dev/null 2>&1 || brew install uv
brew list espeak-ng >/dev/null 2>&1 || brew install espeak-ng

echo "==> Python environment (server/.venv)"
cd "$ROOT/server"
uv sync --frozen 2>/dev/null || uv sync

echo "==> Downloading voice models (one time)"
uv run python scripts/prefetch_models.py $ALL

echo "==> Building the macOS app"
"$ROOT/scripts/build_app.sh"

echo
echo "Done. Start with: open \"$ROOT/build/LexiVoice.app\"  (or scripts/start.sh)"
echo "On first launch, allow LexiVoice in System Settings › Privacy & Security › Accessibility."
