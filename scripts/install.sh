#!/bin/bash
# Development setup from a checkout (end users install the DMG instead: scripts/package.sh).
# Needs uv (https://docs.astral.sh/uv/). Creates server/.venv, downloads the voices and builds a
# development app that runs the server from this checkout.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
ALL=""; [[ "${1:-}" == "--all-engines" ]] && ALL="--all"

[[ "$(uname -m)" == "arm64" ]] || { echo "LexiVoice requires Apple Silicon (arm64)."; exit 1; }
command -v xcrun >/dev/null || { echo "Install Xcode or the Command Line Tools first: xcode-select --install"; exit 1; }
command -v uv >/dev/null || { echo "Install uv first: https://docs.astral.sh/uv/getting-started/installation/"; exit 1; }

echo "==> Python environment (server/.venv)"
cd "$ROOT/server"
EXTRAS=(); [[ -n "$ALL" ]] && EXTRAS=(--extra pocket)
uv sync --frozen "${EXTRAS[@]}"

echo "==> Downloading voice models (one time)"
uv run python scripts/prefetch_models.py $ALL

echo "==> Building the development app"
"$ROOT/scripts/build_app.sh" --dev

echo
echo "Done. Start with: scripts/start.sh"
echo "On first launch, allow LexiVoice in System Settings › Privacy & Security › Accessibility."
