<p align="center">
  <img src="assets/icon.png" width="128" height="128" alt="LexiVoice icon">
</p>

<h1 align="center">LexiVoice</h1>

<p align="center">
  A local read-aloud reader for learning English (and Japanese) from AI chats on macOS. Turn it on in the menu bar, and new AI responses or any text you select are read to you sentence by sentence.
</p>

<p align="center">
  <img alt="macOS 15+" src="https://img.shields.io/badge/macOS-15%2B-black">
  <img alt="Apple Silicon" src="https://img.shields.io/badge/Apple%20Silicon-only-555555">
  <img alt="Swift 6" src="https://img.shields.io/badge/Swift-6-F05138">
  <img alt="Python 3.12" src="https://img.shields.io/badge/Python-3.12-3776AB">
  <img alt="Runs offline" src="https://img.shields.io/badge/runs-offline-brightgreen">
  <img alt="License: MIT" src="https://img.shields.io/badge/license-MIT-blue">
</p>

<p align="center">
  <b>English</b> · <a href="README.ko.md">한국어</a> · <a href="README.ja.md">日本語</a>
</p>

## Why

You ask ChatGPT or Claude something in English and get a long answer you can only read, not hear. You find a word you want to remember and end up copying it into a notes app without the sentence it came from. macOS's built-in voice sounds flat and skips Japanese lines mixed into the answer. LexiVoice reads AI responses and selected text aloud with a natural neural voice that runs on your Mac, and keeps the words you save together with their sentence. No account, no cloud TTS, no subscription.

## Features

- **Reads AI responses by itself.** New responses in Safari, Chrome-family browsers and desktop apps such as Claude and Codex are found through the Accessibility API and read as they stream in. Prompts, history and footers are skipped.
- **Reads what you select.** Drag, double-click or triple-click text in any app and reading starts there.
- **English and Japanese voices.** Each sentence is read in a voice of its own language: 13 English voices and the Japanese `jf_alpha` (Kokoro-82M on MLX). Sentences in other languages stay on screen but are silent.
- **Japanese narrator voices (optional).** Two extra narrator voices, female and male, built on Qwen3-TTS (about 3 GB). See [Japanese voices](#japanese-voices).
- **Study player.** The current sentence and word are highlighted, a click replays a sentence, and hotkeys move between sentences.
- **Vocabulary notebook.** Save a word with its sentence, source and date. Search, add notes, back up, and export to CSV, JSON, Anki TSV or Markdown. **Copy for AI** copies the words as a table ready to paste into ChatGPT or Claude.
- **Safari right-click menu.** Select a word and right-click to hear it or see its macOS dictionary entry next to the word. If the Pickle vocabulary app is installed, a third item saves the word and its sentence there; without Pickle the item is hidden.
- **Private by design.** After the one-time download on first launch, nothing leaves the Mac. The speech server listens on 127.0.0.1 only and needs a per-launch token.

## Install

Requires a Mac with Apple Silicon, macOS 15 or later, an internet connection for the first launch, and about 1.7 GB of disk.

### One line (recommended)

Run the same line again to update.

```bash
curl -fsSL https://raw.githubusercontent.com/Ohjackson/LexiVoice/main/scripts/install-latest.sh | bash
```

It downloads the latest release, installs `/Applications/LexiVoice.app` (replacing an older one) and opens it.

### Download

1. Download `LexiVoice-<version>.dmg` from [Releases](https://github.com/Ohjackson/LexiVoice/releases).
2. Open it and drag **LexiVoice** onto **Applications**.
3. The build is signed with a development certificate and not notarized, so macOS blocks the first launch. Allow it under System Settings › Privacy & Security › **Open Anyway**, or run:
   ```bash
   xattr -dr com.apple.quarantine /Applications/LexiVoice.app
   ```

### First launch

1. LexiVoice sets itself up: a private Python, the speech packages, the Kokoro model and voices (about 1 GB, a minute or so on a fast connection). The menu bar shows the progress. Homebrew and a system Python are not needed.
2. System Settings › Privacy & Security › **Accessibility** opens by itself. Turn on the switch next to LexiVoice. macOS does not let an app do this for you. The How to Use window shows a green check once it is on.
3. To use the right-click menu, turn on LexiVoice in Safari › Settings › Extensions and allow it on websites.

If setup fails, for example without internet, choose **Retry Setup** in the menu. The log is `~/Library/Logs/LexiVoice/setup.log`.

### Build from source

You need the Xcode Command Line Tools (`xcode-select --install`) and [uv](https://docs.astral.sh/uv/).

```bash
git clone https://github.com/Ohjackson/LexiVoice.git
cd LexiVoice
./scripts/install.sh    # server/.venv, model download, and a dev build that runs this checkout
./scripts/start.sh      # launch the dev build
```

`./scripts/package.sh` builds `dist/LexiVoice-<version>.dmg`.

### Uninstall

Quit LexiVoice, then run the line below. It also deletes your vocabulary, so export it first. Remove LexiVoice from the Accessibility list as well.

```bash
rm -rf /Applications/LexiVoice.app "$HOME/Library/Application Support/LexiVoice" "$HOME/Library/Logs/LexiVoice"
```

## Usage

The menu bar icon is the on/off switch. While it is off, nothing is captured or read. The menu also holds Speed, Voice, Japanese Voice, Auto-read AI Responses, Read Selected Text (drag) and Spoken Languages.

| Shortcut | Action |
| --- | --- |
| <kbd>⌃</kbd> <kbd>⌥</kbd> <kbd>A</kbd> | Turn LexiVoice on or off |
| <kbd>⌃</kbd> <kbd>⌥</kbd> <kbd>Space</kbd> | Play / pause |
| <kbd>⌃</kbd> <kbd>⌥</kbd> <kbd>←</kbd> / <kbd>→</kbd> | Previous / next sentence |
| <kbd>⌃</kbd> <kbd>⌥</kbd> <kbd>R</kbd> | Repeat the sentence |
| <kbd>⌃</kbd> <kbd>⌥</kbd> <kbd>.</kbd> | Stop |
| <kbd>⌃</kbd> <kbd>⌥</kbd> <kbd>L</kbd> | Jump to the latest response |
| <kbd>⌃</kbd> <kbd>⌥</kbd> <kbd>E</kbd> | Read the selected text |
| <kbd>⌃</kbd> <kbd>⌥</kbd> <kbd>S</kbd> | Save the selected word |
| <kbd>⌘</kbd> <kbd>;</kbd> or <kbd>⌃</kbd> <kbd>⌥</kbd> <kbd>P</kbd> | Show or hide the player |

In the player, click a sentence to replay it. Select a word and press <kbd>⌘</kbd> <kbd>S</kbd> to save it, or right-click › Save with Note…. The book button or menu › **Vocabulary…** opens the notebook. Menu › **How to Use LexiVoice…** shows the same guide inside the app.

> [!NOTE]
> Only English and Japanese are spoken, decided per sentence. A sentence that mixes languages is read whole in one of them, and kanji-only text is skipped because it may be Chinese.

## Japanese voices

| Voice | Engine | Install |
| --- | --- | --- |
| `jf_alpha` (default) | Kokoro-82M | Included in first-launch setup |
| Narrator, female (`female_calm`) | Qwen3-TTS 1.7B | Menu › Japanese Voice › Install Japanese Narrator Voices… (about 3 GB) |
| Narrator, male (`male_calm`) | Qwen3-TTS 1.7B | Same download as above |

Choose the voice under menu › Japanese Voice. The narrator voices follow the Speed setting with the pitch kept. Turn Japanese off under Spoken Languages if you want English only.

## Where your data lives

```
~/Library/Application Support/LexiVoice/vocabulary.sqlite3   # vocabulary
~/Library/Application Support/LexiVoice/                     # private Python, models and voices
~/Library/Logs/LexiVoice/                                     # setup and server logs
```

Vocabulary… › Backup copies the database. Updating the app re-syncs only the speech server environment and keeps your vocabulary.

## Development

```bash
./scripts/install.sh                    # server/.venv, models and a dev build
./scripts/start.sh                      # run the dev build against this checkout
./scripts/start.sh --debug-log         # same, with debug logging
```

`cd app && swift test` runs the Swift unit tests (capture, segmentation, tracking, playback, vocabulary). `cd server && uv run pytest` runs the speech server tests. `tests/e2e/stream.html` is a local streaming chat page for end-to-end checks, and `bench/bench.py` measures latency, real-time factor, memory and word error rate.

| Path | Purpose |
| --- | --- |
| `app/Sources/LexiVoiceCore` | Capture (Accessibility), sentence splitting, response tracking, playback, vocabulary, TTS clients |
| `app/Sources/LexiVoice` | Menu bar app and windows |
| `server/` | Loopback-only FastAPI speech server: kokoro (MLX, default), kokoro-onnx, qwen3-ja, pocket |
| `safari/` | Safari web extension built into the app |
| `scripts/` | Install, build, package and launch scripts |
| `docs/` | [Architecture](docs/ARCHITECTURE.md), [verification](docs/VERIFICATION.md), [limitations and backlog](docs/LIMITATIONS_AND_BACKLOG.md) |

## Licences of bundled components

- Kokoro weights: Apache-2.0. mlx-audio, kokoro-onnx: MIT. misaki: Apache-2.0.
- espeak-ng: GPL-3. It is installed at first launch as a separate shared library from the `espeakng-loader` package and is not linked into the app.
- Pocket TTS (optional): weights CC-BY-4.0, some voices CC-BY-NC.

## License

[MIT](LICENSE) © 2026 Jaehyun Ahn
