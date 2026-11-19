# Verification report (2026-11-14)

Machine: Apple M5, 32 GB RAM, macOS 27.2, Xcode 27.2 / Swift 6.4, Python 3.12 (uv).
Status words:
- **Verified**: the real thing was run and observed.
- **Partial**: some of it was run.
- **Not verified**: it was not run, and the reason is given.

## Automated tests

| Suite | Result |
|---|---|
| Swift `LexiVoiceCoreTests` (`cd app && swift test`) | **48 passed**, 0 failed |
| Server fast tests (`cd server && uv run pytest`) | **9 passed**. The engines are fake; the tests cover auth, origin/host checks, limits, errors and headers |
| Server real-model test (`uv run pytest -m model`) | passed: Kokoro MLX returns exact, monotonic word timestamps |

The Swift suites cover:
- Markdown parsing, sentence splitting, normalization (Street vs Saint), streaming hold-back.
- Tracker events: live vs historical, regenerate, finish, re-open.
- Playback: sequence, prefetch, pause/resume, single-sentence replay, rapid clicks, auto-play off, placeholders, errors.
- Vocabulary: dedupe, search, delete, export, backup, persistence.
- The class-based locator: user turns excluded, blocks, code, tables.
- The growth detector:
  - never reads the prompt, history or composer;
  - handles a delayed answer and a second response;
  - does not read a conversation while it loads;
  - handles the first message of an empty chat;
  - skips the empty overlay web area;
  - detects growth above fixed text under the answer (for example a disclaimer).
- Read on drag: gesture classification, blocked apps (password managers), repeat suppression.
- Spoken languages: English, Korean, Japanese, Chinese (kanji only), French, Spanish, numbers only, Korean with English words, Japanese with English words; sentences in other languages become silent lines.
- Japanese: sentence splitting without spaces, streaming hold-back, long sentences split at 、, morpheme word highlight (dakuten kept), vocabulary keys, `englishOnly` migration.
- Two voices: each sentence uses its language's voice, a Japanese voice change applies from the next Japanese sentence, a missing or failing Japanese voice silences only Japanese sentences and is reported once, and Japanese never falls back to an English voice.

## TTS quality and speed (bench/bench.py, 12 test sentences)

WER is from an ASR round trip with Parakeet-TDT 0.6B. Lower is better.

| Engine / voice | Load | Peak RSS | Median synth / sentence | Median RTF | WER |
|---|---|---|---|---|---|
| **kokoro (MLX) af_heart**, default | 0.54 s | 842 MB | **0.225 s** | **0.052** | 0.025 |
| kokoro (MLX) bf_emma | 0.53 s | – | 0.230 s | – | 0.025 |
| kokoro-onnx (CPU) | – | 703–737 MB | 0.63–0.75 s | ~0.18 | 0.037–0.046 |
| pocket | 6.5–25.8 s | 1.07–1.39 GB | 0.36–0.39 s | 0.099 | 0.042 (dropped "$3.5 billion") |
| qwen3 0.6B | 50 s | 3.58 GB | 2.58 s | 0.49 | 0.025 |
| qwen3 1.7B (bench only) | 66 s | 5.9 GB | 3.71 s | 0.70 | 0.013 |

Notes:
- Most engines read "St." as "Saint". The app's normalizer expands it to "Street" after a capitalized street name before synthesis.
- WER counts "Dr." vs "doctor" as an error, which is a scoring artifact.
- Naturalness was **not** measured with listeners (no MOS). Kokoro was chosen as the default because it combines low WER, about 0.2 s per sentence, exact word timings and Apache-2.0 weights.

## Offline and privacy

- **Verified.** The server ran inside a `sandbox-exec` profile that denies all network access:
  - ready in about 4 s;
  - synthesis in 179–196 ms with exact timings;
  - ONNX fallback works.
- **Verified.** Requests are rejected with 401 when the token is missing and 403 when an `Origin` header or a non-loopback `Host` is present.
- **Verified.** The server process exits when the app quits (parent-pid watchdog).
- **Verified, Chrome E2E.** The log contains no prompt text, no old answer and no composer draft (0 matches for "PRIVATE" or "old answer").

## App behaviour (`--self-test`, real app, real server)

**Verified:**
- server ready in about 4.3 s after launch;
- first audio 265 ms after the text arrives;
- the word highlight advances;
- auto-advance to the next sentence;
- pause and resume;
- clicking a sentence plays only that sentence;
- rapid clicks settle on the last one;
- saving a word with its context;
- the vocabulary persists after quitting.

## System-wide detection (end to end)

All runs used `tests/e2e/stream.html`, served from 127.0.0.1. The page imitates a chat:
- turns in `<main>` as articles with hidden "said:" headings;
- private user prompts, an old answer, and a composer with a private draft;
- answers streamed word by word every 70 ms.

| Scenario | Result |
|---|---|
| Chrome: new response is auto-read; old answer and prompts are not | **Verified.** All 4 sentences were read in order with word highlighting |
| Chrome: a second response arrives later | **Verified.** It was read from the start. If it arrives while the first is still playing, it interrupts the first by design |
| Chrome: regenerate replaces the answer mid-read | **Verified.** Playback switched to the regenerated text |
| Chrome: scan cost in growth mode (small page) | **Verified.** Median 6.4 ms, max 13 ms |
| Chrome: fixed footer text below the answer, Chrome visible but **not** the front app | **Verified.** Both responses read; prompt, history and footer never read (0 matches) |
| Read on drag (select text with the mouse) | **Partial.** Unit tests only. The background check could not reach the test window on another Space, and showing a window was not allowed during the session. Needs one manual try |
| DMG install from scratch (old app, Application Support and logs deleted first) | **Verified.** First launch: Python 3.12 and 103 packages installed by the bundled uv, model and 13 voices downloaded, server ready after 58 s, self-test passes (first audio 361 ms). Second launch: setup skipped, 10 s. Updated build: re-sync only, a few seconds |
| How to Use guide | **Verified offscreen.** `--render-guide` shows the Accessibility state (on), the voice state, the four steps and the shortcuts. Headless self-test does not open it and does not mark it as shown. Not opened on screen during this session |
| One-line install (`install-latest.sh`) | **Verified into a scratch folder**, piped into `bash` as in the README: from a local DMG, and downloading the published v0.2.0 release with `gh`. No quarantine flag on the installed app. The `gh api …/contents/…` fetch of the script itself works only once the script is pushed |
| Accessibility settings opened automatically | **Not run.** It builds and the 48 tests pass. It was not launched, to keep this Mac uninstalled. `--self-test` and `--headless` skip it |
| Gatekeeper on the DMG app | **Expected rejection.** `spctl` rejects it (Apple Development signature, not notarized); a downloaded copy needs "Open Anyway" |
| Accessibility permission after reinstall | **Not checked.** Same identity and bundle id as before, so it should still apply; confirm in System Settings |
| Safari (class-based locator) | **Not verified live.** All Safari windows were on another Space, and macOS lists only current-Space windows through AX. Opening a test window via AppleScript waited on the Automation prompt and timed out. Covered by unit tests only |
| Claude desktop (Electron) | **Partial.** After skipping the empty overlay web view, the real tree is visible: claude.ai content, DOM classes, a `main` landmark, articles, 99 blocks. The live check did not trigger, because the visible conversation did not change during a 30 s recording; the window was most likely showing another view. One full scan costs about 100 ms, so the throttle was added |
| ChatGPT/Codex desktop (com.openai.codex, Electron) | **Partial.** Web area and `main` landmark visible, 48 blocks. Not tested live, because sending a prompt needs your permission |
| Real chatgpt.com / claude.ai responses | **Not verified.** Sending prompts to these services was not authorized |

## DMG install regression (2026-11-14)

```bash
./scripts/package.sh                                   # dist/LexiVoice-<version>.dmg
rm -rf /Applications/LexiVoice.app "$HOME/Library/Application Support/LexiVoice" "$HOME/Library/Logs/LexiVoice"
MNT=$(mktemp -d); hdiutil attach -nobrowse -readonly -mountpoint "$MNT" dist/LexiVoice-*.dmg
ditto "$MNT/LexiVoice.app" /Applications/LexiVoice.app; hdiutil detach "$MNT"
open -W -g /Applications/LexiVoice.app --args --self-test --headless   # first launch runs setup; no windows
cat ~/Library/Logs/LexiVoice/setup.log; grep SELFTEST ~/Library/Logs/LexiVoice/debug-events.log
```

## How to reproduce

```bash
./scripts/install.sh
cd app && swift test && cd ..
(cd server && uv run pytest && uv run pytest -m model)
(cd server && uv run python ../bench/bench.py all && uv run python ../bench/bench.py wer && uv run python ../bench/bench.py report)
# E2E (Chrome): enable the localhost test profile, start the page server, then the app with the debug log
defaults write app.lexivoice.LexiVoice enableLocalTestProfile -bool true
python3 -m http.server 8765 --bind 127.0.0.1 -d tests/e2e &
scripts/start.sh --debug-log
open -na "Google Chrome" --args --new-window "http://127.0.0.1:8765/stream.html?auto=1&second=20000"
grep "sentence [0-9]" ~/Library/Logs/LexiVoice/debug-events.log
defaults write app.lexivoice.LexiVoice enableLocalTestProfile -bool false
```
