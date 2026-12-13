<p align="center"><img src="assets/icon.png" width="128" alt="LexiVoice icon"></p>

# LexiVoice

LexiVoice is a free, local English-learning reader for macOS on Apple Silicon.

- **Finds AI responses system-wide** through the Accessibility API: in Safari, in Chromium browsers and in Electron desktop apps.
- **Reads them aloud** one sentence at a time with Kokoro-82M on MLX. **English and Japanese are spoken**, each sentence with a voice of its own language (English: the Voice menu, Japanese: `jf_alpha` by default). Sentences in other languages stay in the transcript but are silent. Either language can be turned off under Spoken Languages.
- **Helps you study**: it highlights the current sentence and word, replays a sentence when you click it, and saves words with their context to a local SQLite vocabulary.

Nothing leaves the machine after the one-time download on first launch.

## Install
Requirements: a Mac with Apple Silicon, macOS 15 or later, internet for the first launch, and about 1.7 GB of disk.

### One line (recommended)
The repository is private, so this uses the [GitHub CLI](https://cli.github.com), signed in once with `gh auth login`:
```bash
gh api repos/Ohjackson/LexiVoice/contents/scripts/install-latest.sh -H "Accept: application/vnd.github.raw" | bash
```
It downloads the latest release, installs `/Applications/LexiVoice.app` (replacing an older one) and opens it. Run the same line again to update. Then:
1. The first launch sets the app up by itself: a private Python, the speech packages, the Kokoro model and 13 voices (about 1 GB, a minute or so on a fast connection). The menu bar shows the progress. Homebrew, a system Python and this repository are not needed.
2. LexiVoice opens **System Settings › Privacy & Security › Accessibility** and the **How to Use** guide by itself. Turn on the switch next to LexiVoice; the guide shows a green check when it is on. macOS does not let an app turn this on for you.

### From the DMG
1. Download `LexiVoice-<version>.dmg` from the [latest release](https://github.com/Ohjackson/LexiVoice/releases/latest). Open it and drag **LexiVoice** onto **Applications**.
2. A downloaded copy is blocked on first launch, because this build is signed with a development certificate and not notarized. Allow it in System Settings › Privacy & Security › "Open Anyway", or run:
   ```bash
   xattr -dr com.apple.quarantine /Applications/LexiVoice.app
   ```
3. Continue with the two steps above: the automatic setup, then the Accessibility switch.

If setup fails (for example without internet), choose **Retry Setup** in the menu. The log is `~/Library/Logs/LexiVoice/setup.log`.

### Uninstall
Quit LexiVoice, then delete:
```bash
rm -rf /Applications/LexiVoice.app "$HOME/Library/Application Support/LexiVoice" "$HOME/Library/Logs/LexiVoice"
```
The vocabulary is in that Application Support folder, so export it first if you want to keep it. Remove LexiVoice from the Accessibility list in System Settings as well.

### Build from source
```bash
./scripts/package.sh            # dist/LexiVoice-<version>.dmg (needs Xcode tools and uv)
./scripts/install.sh            # development: server/.venv, models, and a dev build that runs this checkout
./scripts/start.sh              # launch the development build
```

## Use
The in-app guide (menu bar › **How to Use LexiVoice…**) covers the same points.

- The menu bar icon is the on/off switch (⌃⌥A). When it is off, nothing is captured or read.
- The menu bar menu also holds Speed, Voice (English), Japanese Voice, "Auto-read AI Responses", "Read Selected Text (drag)" and Spoken Languages (English / Japanese).
- Japanese Voice › "Install Japanese Narrator Voices… (about 3 GB)" downloads two optional narrator voices (female and male, Qwen3-TTS). The item disappears once they are installed.
- While on, select text with the mouse in any app (drag, double or triple click) and it is read from there.
- New AI responses in windows you can see are read automatically.
- Playback hotkeys, all ⌃⌥ + key:
  - Space: play/pause
  - ← / →: previous / next sentence
  - R: repeat
  - Period: stop
  - L: jump to the latest response
- **⌘;** shows or hides the player from any app (⌃⌥P does the same).
- In the player:
  - Click a sentence to replay it.
  - Select a word and press ⌘S to save it, or right-click › Save with Note….
- Read or save text from any app:
  - ⌃⌥E reads the selection.
  - ⌃⌥S saves the selected word.
- **Vocabulary…** (menu bar or the book button in the player): a table of saved words with their sentence, source and date, plus search, notes, delete, backup and export to CSV, JSON, Anki TSV or a Markdown table.
  - **Copy for AI** copies the selected words (or all shown) as a Markdown table with a study request, ready to paste into ChatGPT or Claude.
  - The data is in `~/Library/Application Support/LexiVoice/vocabulary.sqlite3`.
- **Safari right-click menu** (turn on LexiVoice in Safari › Settings › Extensions and allow it on websites). Select a word and right-click:
  - "Pickle에 저장" sends the word and its sentence to the Pickle app, which saves it in the "웹에서 모은 단어" day in the background and shows a notification.
  - "LexiVoice로 듣기" reads the word aloud.
  - "사전 보기" shows the macOS dictionary entry next to the word, with Save and Listen buttons.

## Layout
- `app/`: Swift package.
  - `LexiVoiceCore` holds capture (AX locators and the growth detector), segmentation, the tracker, playback, the vocabulary store and the TTS clients.
  - `LexiVoice` is the menu-bar UI.
- `safari/`: the Safari web extension built into the app (`Resources/` for the page and menu scripts, `Handler/` for the Mac side that opens `vocaday://` and `lexivoice://` links and reads the dictionary).
- `server/`: loopback-only FastAPI TTS sidecar with replaceable engine adapters: kokoro (MLX), kokoro-onnx, pocket and qwen3.
- `bench/bench.py`: reproducible TTS benchmark measuring latency, RTF, RSS and ASR WER.
- `tests/e2e/stream.html`: a local streaming AI-chat simulator for end-to-end checks.
- `scripts/`: `install-latest.sh` (one-line install), `package.sh` (DMG), `build_app.sh` (app bundle, `--dev` for a checkout build), `install.sh` and `start.sh` (development), `make_icon.swift` (draws `assets/icon.png`).
- `docs/`:
  - [ARCHITECTURE.md](docs/ARCHITECTURE.md)
  - [VERIFICATION.md](docs/VERIFICATION.md)
  - [LIMITATIONS_AND_BACKLOG.md](docs/LIMITATIONS_AND_BACKLOG.md)

## Status (2026-11-14)
- **Verified**
  - Tests: 48 Swift unit tests, 9 server tests and the real-model timestamp test pass.
  - DMG install from scratch: with no previous install, the app from the DMG sets itself up on first launch (about 1 minute on a fast connection) and the headless self-test passes. Later launches skip setup.
  - Offline server: it runs in a no-network sandbox.
  - Chrome end to end: new responses are auto-read even when Chrome is visible but not in front; a second response and regenerate are handled; prompts, history and footer text are never read.
- **Partial**
  - Read on drag and the spoken-language rule while dragging: covered by unit tests, not yet tried by hand.
  - Claude desktop and ChatGPT/Codex desktop: the accessibility trees are readable, but live detection there has not been observed.
- **Not verified**
  - Safari live run.
  - Real chatgpt.com / claude.ai responses.

Licences:
- Kokoro weights: Apache-2.0. mlx-audio, kokoro-onnx: MIT. misaki: Apache-2.0.
- espeak-ng: GPL-3. It comes as a separate shared library in the `espeakng-loader` package, installed at first launch, and is not linked into the app.
- Pocket TTS: weights CC-BY-4.0, some voices CC-BY-NC. It is optional.
