# LexiVoice

LexiVoice is a free, local English-learning reader for macOS on Apple Silicon.

- **Finds AI responses system-wide** through the Accessibility API: in Safari, in Chromium browsers and in Electron desktop apps.
- **Reads them aloud** one sentence at a time with Kokoro-82M on MLX.
- **Helps you study**: it highlights the current sentence and word, replays a sentence when you click it, and saves words with their context to a local SQLite vocabulary.

Nothing leaves the machine after the one-time model download.

## Setup
```bash
./scripts/install.sh            # brew uv + espeak-ng, Python env, model download, app build (--all-engines for Pocket/Qwen3)
./scripts/install_app.sh        # install /Applications/LexiVoice.app (server goes to ~/Library/Application Support/LexiVoice)
open /Applications/LexiVoice.app
```
For development, `./scripts/start.sh` runs the build in `build/` instead.
Then turn on LexiVoice in System Settings › Privacy & Security › Accessibility.

## Use
- The menu bar icon is the on/off switch (⌃⌥A). When it is off, nothing is captured or read.
- The menu bar menu also holds Speed, Voice, "Auto-read AI Responses" and "Read Selected Text (drag)".
- While on, select text with the mouse in any app (drag, double or triple click) and it is read from there.
- New AI responses in windows you can see are read automatically.
- Playback hotkeys, all ⌃⌥ + key:
  - Space: play/pause
  - ← / →: previous / next sentence
  - R: repeat
  - Period: stop
  - L: jump to the latest response
- In the player:
  - Click a sentence to replay it.
  - Select a word and press ⌘S to save it, or right-click › Save with Note….
- Read or save text from any app:
  - ⌃⌥E reads the selection.
  - ⌃⌥S saves the selected word.
- **Vocabulary…**: search, notes, delete, and export to CSV, JSON or Anki TSV, plus backup.

## Layout
- `app/`: Swift package.
  - `LexiVoiceCore` holds capture (AX locators and the growth detector), segmentation, the tracker, playback, the vocabulary store and the TTS clients.
  - `LexiVoice` is the menu-bar UI.
- `server/`: loopback-only FastAPI TTS sidecar with replaceable engine adapters: kokoro (MLX), kokoro-onnx, pocket and qwen3.
- `bench/bench.py`: reproducible TTS benchmark measuring latency, RTF, RSS and ASR WER.
- `tests/e2e/stream.html`: a local streaming AI-chat simulator for end-to-end checks.
- `docs/`:
  - [ARCHITECTURE.md](docs/ARCHITECTURE.md)
  - [VERIFICATION.md](docs/VERIFICATION.md)
  - [LIMITATIONS_AND_BACKLOG.md](docs/LIMITATIONS_AND_BACKLOG.md)

## Status (2026-11-14)
- **Verified**
  - Tests: 45 Swift unit tests, 9 server tests and the real-model timestamp test pass.
  - Offline server: it runs in a no-network sandbox.
  - Installed app: headless self-test passes from `/Applications`, and the Accessibility permission applies.
  - Chrome end to end: new responses are auto-read even when Chrome is visible but not in front; a second response and regenerate are handled; prompts, history and footer text are never read.
- **Partial**
  - Read on drag: covered by unit tests, not yet tried by hand.
  - Claude desktop and ChatGPT/Codex desktop: the accessibility trees are readable, but live detection there has not been observed.
- **Not verified**
  - Safari live run.
  - Real chatgpt.com / claude.ai responses.

Licences:
- Kokoro weights: Apache-2.0. mlx-audio, kokoro-onnx: MIT. misaki: Apache-2.0.
- espeak-ng: GPL-3, used as an external Homebrew library.
- Pocket TTS: weights CC-BY-4.0, some voices CC-BY-NC. It is optional.
