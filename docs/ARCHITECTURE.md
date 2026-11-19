# LexiVoice architecture

LexiVoice is a menu-bar app for macOS on Apple Silicon. It finds AI responses anywhere on the system, reads them aloud with a local neural voice one sentence at a time, and turns the transcript into a study surface: click to replay, word highlighting, and a vocabulary notebook. Everything runs on the machine. The only network use is the one-time model download at install.

```
┌──────────────── LexiVoice.app (Swift, AppKit + SwiftUI, LSUIElement) ────────────────┐
│                                                                                       │
│  CaptureService ──snapshots──▶ ResponseTracker ──events──▶ PlaybackController ──▶ UI   │
│   (AX observer +    (pure)       (sentences, live/          (prefetch, cache,     Player panel│
│    0.35 s poll)                   finished, revisions)       word timer)          Vocabulary  │
│        │                                                       │                  Settings    │
│        │ class-based locator (WebKit, Safari)                 │ SpeechSynthesizing           │
│        │ growth detector (Chromium / Electron)                ▼                              │
│        │                                            FallbackSynthesizer                      │
│        │                                     server ─▶ kokoro-onnx ─▶ AVSpeechSynthesizer     │
│        │                                                       │ HTTP 127.0.0.1, token       │
│  VocabularyStore (SQLite, WAL)                                 ▼                              │
└────────────────────────────────────────────── lexivoice-server (Python, FastAPI) ────────────┘
                                                 EngineManager: kokoro (MLX, default) · kokoro-onnx
                                                                · pocket · qwen3 (lazy, LRU, cache)
```

## Process model

| Process | Role | Lifetime |
|---|---|---|
| `LexiVoice.app` | Capture, playback, UI, vocabulary | Login item / manual |
| `lexivoice-server` | TTS inference | Child of the app. A parent-pid watchdog stops it when the app exits. It restarts with backoff and counts as failed after more than 4 restarts in 5 minutes. |

The server binds a random loopback port and prints `LEXIVOICE_READY port=N`.

Every request must carry the `X-LexiVoice-Token` header, which holds a random value passed through the environment. The server also refuses:
- requests that carry an `Origin` header, so web pages cannot reach it;
- non-loopback `Host` headers, which blocks DNS rebinding.

In offline mode, `HF_HUB_OFFLINE=1` ensures the server never downloads anything at runtime.

## Capture (system-wide)

`CaptureService` attaches an `AXObserver` to every running app that is either a supported AI desktop app (by bundle id) or a browser:
- Notifications watched: value changed, created, destroyed, live region, load complete, focus and title.
- Notifications are debounced to 150 ms.
- A 0.35 s poll covers what Chromium and WebKit coalesce.
- Supported apps whose windows are visible on the current Space are also checked every ~1.4 s, so a response in a window you can see is followed without clicking it.
- An app with a live response stays "hot" for 30 s, so it keeps being followed when it goes to the background.
- The menu bar switch (`enabled`) stops capture and playback entirely.

Privacy gate, in this order:
1. **App gate.** Only apps in `SiteProfiles` (AI apps) or in the browser list are observed at all.
2. **Host gate.** Inside a browser, the URL of the visible tab is read first. If the host is not an enabled AI site, nothing else is read. If the focused window is not an AI site, up to 6 other windows are checked, reading only their URL.
3. **Element gate.** Only text inside what the locator identifies as the assistant's response is turned into blocks. Excluded from reading:
   - user messages;
   - navigation, banner and complementary landmarks;
   - text fields: the composer, so a prompt being typed is never read;
   - buttons and other controls.

Two locators produce a `ResponseSnapshot`:

- **Class-based (`ResponseLocator.responses`).** WebKit (Safari) and Electron expose `AXDOMClassList`. Each site profile lists class markers for responses (for example `markdown` on ChatGPT and `font-claude-response` on Claude) and class markers that exclude user turns. The outermost match is a response. `blocks(from:)` turns the subtree into paragraphs, headings, list items, quotes, code and tables, using AX roles and line geometry.
- **Growth-based (`GrowthDetector`).** Chrome, Edge, Brave and Arc leave `AXDOMClassList` empty in Chromium's basic accessibility mode. It is used whenever the class locator finds nothing in a Chromium-based app or in a native app.
  - Scope: the whole conversation area, meaning the ARIA `main` landmark minus excluded parts. Each block carries its AX path.
  - The first look at a window is a baseline: nothing already on screen is read.
  - A response starts only when the **last block's text gets longer** (token streaming). Whole blocks appearing at once do not start one, whether a prompt or a conversation rendering while it loads.
  - The response's turn is the child of the lowest common ancestor of the growing block and a block from an earlier turn. The prompt is a sibling turn, so it is never included.
  - A non-append change above the response (switching conversation, navigation) resets the baseline. A change inside the response (regenerate, re-render) is followed.
  - Hidden turn headings such as "ChatGPT said:" are dropped.
  - Reads are throttled to at most ~20 % of one core: the minimum interval is max(0.3 s, 5 × the last scan cost).

Chromium and Electron build their web accessibility tree only on request. LexiVoice sets `AXManualAccessibility`, which the Electron docs describe as the opt-in for assistive apps. It falls back to `AXEnhancedUserInterface` after 6 scans that find no web area. Electron windows can stack an empty overlay web view above the real one, so `findWebArea` skips web areas that contain only `AXEmptyGroup` children.

## From snapshots to speech

- **`ResponseTracker`** (pure, injected clock) turns repeated snapshots into the events `newResponse(live)`, `becameLive`, `appended`, `revised` and `finished`.
  - A response is *live*, and so eligible for auto-play, in any of these cases:
    - it was observed growing;
    - it appeared as index + 1 in the same conversation;
    - the growth detector produced it (`observedGrowing`).
  - Finished means 1.4 s without change.
  - Re-opening a finished response that grows again is handled.
- **`SentenceSegmenter`**, after `MarkdownBlocks`:
  - Splits sentences while handling abbreviations, decimals, initials, ellipses and quotes.
  - Holds back the last sentence until more text arrives or the response is final, so a half-streamed sentence is never spoken.
  - Long sentences are split at about 280 characters.
  - Code blocks are shown as placeholders, hidden or read line by line. Tables are read row by row or shown as a placeholder.
  - Japanese sentences end at 。！？ with no space after them; closing 」』） stay with the sentence. Long Japanese sentences are split at 、 at about 93 characters (a third of the English limit).
  - **Spoken languages** (menu "Spoken Languages ▸ English / Japanese", setting `spokenLanguages`): `LanguageGate.language(of:)` gives each sentence `.english`, `.japanese` or nil.
    - Hiragana or Katakana present: Japanese. If Latin letters outnumber the Japanese characters and the sentence passes the English rule, it is English.
    - Kanji without kana (possibly Chinese): not read.
    - English rule (unchanged): a sentence whose letters are less than 70 % Latin is not English. Short Latin text counts as English. Longer Latin text goes to `NLLanguageRecognizer`, and is rejected only when another language has at least 0.7 probability and English less than 0.15.
    - A sentence with no language, or one whose language is turned off, stays in the transcript as a silent line. Read on drag ignores a selection with no sentence in a spoken language.
    - The old `englishOnly` setting is migrated once: on → English only, off → English and Japanese. A new install speaks both.
- **`SpeechNormalizer`** produces the *spoken* form. The *display* form is kept for the transcript. It handles:
  - citation markers; URLs are spoken as "link";
  - "St." read as Street after a capitalized word and as Saint before a name, plus e.g. and i.e.;
  - arrows, "&", markdown symbols and emoji.
- **`PlaybackController`** (@MainActor):
  - A generation counter cancels stale work.
  - Prefetches 2 sentences ahead and keeps an LRU audio cache.
  - Supports single-sentence replay, pause and resume mid-sentence, previous, next, repeat, speed and voice.
  - Picks the voice per sentence by its language: `voice` (English) or `japaneseVoice` (default `kokoro/jf_alpha`). The cache key includes the voice, so prefetch, replay and a voice change mid-response all work per sentence; a new Japanese voice applies from the next Japanese sentence.
  - If the Japanese voice is missing from the server (`/engines` voices with `lang == "ja"`) or fails, that sentence becomes a silent line (`silenced`), reading goes on, and the user is told once. Japanese never falls back to the English Kokoro ONNX or macOS voices.
  - A 30 Hz word timer drives the word highlight from the engine's word timings: exact for Kokoro MLX, estimated for the others.

## TTS engines (server)

Every engine implements `load`, `synthesize(text, voice, speed) → Synthesis(audio, sample_rate, words, timings_exact)` and `unload`. Adding an engine means one class plus one line in the `ENGINE_CLASSES` registry.

| Engine id | Model | Word timings | Notes |
|---|---|---|---|
| `kokoro` (default) | Kokoro-82M bf16 via mlx-audio | exact (duration predictor) | 13 English voices. misaki G2P, with espeak-ng (`espeakng-loader` wheel) for unknown words |
| `kokoro-onnx` | Kokoro-82M ONNX, CPU | estimated | Fallback when MLX is unavailable |
| `pocket` | Kyutai Pocket TTS | estimated | No speed control |
| `qwen3` | Qwen3-TTS 0.6B CustomVoice (MLX) | estimated | Highest quality on some text, but about 10× slower |

`EngineManager` loads engines lazily, keeps at most 2 in memory with LRU eviction, caches 96 WAV results, caps text at 1200 characters and clamps speed to 0.5–2×. The app-side `FallbackSynthesizer` tries the server, then `kokoro-onnx`, then the macOS system voice, and reports why it fell back.

## Learning features

- **How to Use guide** (`GuideView`): opens on first launch (`guideShown` in user defaults), on every launch while Accessibility access is missing, and from the menu bar. While access is missing, LexiVoice also registers itself in the Accessibility list (`AXIsProcessTrustedWithOptions` prompt) and opens that settings page, so only the switch is left. When the switch is turned on, the guide comes back to the front with a green check. It shows the Accessibility state with a button to grant it, the voice state with a test sentence, the four ways to use the app, and the shortcut list.
- **Transcript** (`TranscriptView`, NSTextView):
  - Appends in place while streaming; highlights the current sentence and word.
  - A click with no selection replays that sentence.
  - Select a word and press ⌘S, or use the context menu, to save it. You can also save it with a note.
- **Global hotkeys**, all ⌃⌥ + key:
  - Space: play/pause. ←/→: previous/next. R: repeat. Period: stop.
  - S: save the selection from any app. E: read the selection. A: turn LexiVoice on or off. P: show or hide the player. L: jump to the latest response.
- **⌘;** also shows or hides the player, like a quick-note app: the player opens in front with keyboard focus, and the next press closes it. While LexiVoice runs, ⌘; no longer reaches other apps (in some text editors it checks spelling).
- **`VocabularyStore`** (SQLite with WAL and `user_version` migrations). Each entry holds the term, the context sentence, the source app, title and URL, notes, and a times-saved counter.
  - The same term saved in the same context counts once.
  - Supports search, delete and notes.
  - Exports to CSV, JSON and Anki TSV.
  - Backs up with `VACUUM INTO`.

## Read on drag

`DragReader` watches mouse-up events from other apps with a global `NSEvent` monitor. It runs only while the switch and the "Read Selected Text" option are on.

1. `SelectionTrigger` decides whether the gesture was a drag (8 pt or more) or a double/triple click. It drops selections from password managers and repeats of the same text within 2.5 s.
2. After 180 ms, the selection is read through Accessibility only:
   - `AXSelectedText` of the focused element;
   - for web content, `AXSelectedTextMarkerRange` → `AXStringForTextMarkerRange`.

   The clipboard is never touched on a drag. The explicit ⌃⌥E hotkey may still fall back to a simulated ⌘C and restores the clipboard afterwards.
3. The text replaces the current playback.

## Detection approaches compared

| Approach | Coverage | Accuracy | Cost / permissions | Status |
|---|---|---|---|---|
| Accessibility, DOM class markers | Safari, Electron apps that expose classes | High while the markers match the site | Accessibility | Used |
| Accessibility, growth detection | Chromium browsers, Electron and native apps | Good for streamed answers; misses answers that appear in one piece | Accessibility, about 6–100 ms per scan | Used |
| User selection (drag, ⌃⌥E) | Any app with selectable text | Exact, since the user chooses | Accessibility | Used |
| Browser extension (Safari Web Extension / Chrome) reading the DOM | One browser each | Highest on the web: real DOM, MutationObserver, "generating" state | Separate install per browser, plus native messaging to the app | Backlog |
| Screen OCR (ScreenCaptureKit + Vision) | Anything on screen | Lower; loses structure | Screen Recording permission, GPU/CPU every frame | Not planned |
| Calling the AI through its API inside LexiVoice | Only LexiVoice's own chat | Exact | API keys and a different product | Out of scope |

## Packaging and first launch

`scripts/package.sh` builds the self-contained app and wraps it in `dist/LexiVoice-<version>.dmg`, which holds the app and an Applications shortcut. `scripts/install-latest.sh` installs the DMG of the latest GitHub release with the GitHub CLI. Files fetched that way carry no quarantine flag, so Gatekeeper does not ask.

What the bundle holds (about 34 MB; the DMG is about 18 MB):
- `Contents/MacOS/LexiVoice`: the Swift app.
- `Contents/Resources/server`: the speech server's source, `pyproject.toml` and `uv.lock`, without a virtualenv.
- `Contents/Resources/bin/uv`: the uv binary, signed with the app.
- `Contents/Resources/AppIcon.icns`: drawn by `scripts/make_icon.swift`.

On launch, `ServerSetup` prepares `~/Library/Application Support/LexiVoice` before the server starts:
1. **Environment.** It runs when the stamp `.setup-env` (SHA-256 of `uv.lock` and the app version) is missing or different, or the virtualenv is missing.
   - It copies the bundled server source to `server/`, keeping an existing `.venv`.
   - It runs `uv sync --frozen --no-dev`. uv's own config, Homebrew and system Pythons are ignored (`UV_NO_CONFIG`, `UV_PYTHON_PREFERENCE=only-managed`), and its Python and cache stay in `python/` and `uv-cache/`.
   - So an app update with a new lock file re-syncs, and an unchanged update does nothing.
2. **Voices.** It runs when `.setup-models` is not the current model version (`kokoro-mlx-v2-ja` since the Japanese voice, so existing installs run it once more). `scripts/prefetch_models.py` downloads the Kokoro MLX model and warms the English and Japanese voices into `huggingface/`, and prints `PROGRESS i/n label` lines that the menu bar status shows.
   - The Japanese narrator voices (Qwen3-TTS, about 3 GB) are not part of setup. Japanese Voice › Install… runs `prefetch_models.py --qwen-ja` with the same progress lines, then restarts the server so `/engines` lists `qwen3-ja`.
3. The server starts with `HF_HOME` and `LEXIVOICE_MODELS` pointing into that folder, offline when possible.

A failure leaves the stamps unwritten, so **Retry Setup** in the menu starts again where it stopped. uv and Hugging Face skip what they already downloaded. Output goes to `~/Library/Logs/LexiVoice/setup.log`.

Development builds (`build_app.sh --dev`, used by `start.sh` and `install.sh`) set `LexiVoiceServerRoot` in Info.plist. They run the server from the checkout's `server/.venv` and skip step 1.

Signing: the build uses the first Developer ID or Apple Development identity in the keychain (`LEXIVOICE_SIGN_ID` overrides), with the hardened runtime. A stable identity keeps the Accessibility permission across updates. The app is not notarized, so Gatekeeper blocks the first launch of a downloaded copy until the user allows it.

## Data locations

| What | Where |
|---|---|
| App | `/Applications/LexiVoice.app` (from the DMG) |
| Speech server and its Python | `~/Library/Application Support/LexiVoice/server`, `python/`, `uv-cache/` |
| Models | `~/Library/Application Support/LexiVoice/huggingface` and `models/` (optional ONNX files) |
| Vocabulary | `~/Library/Application Support/LexiVoice/vocabulary.sqlite3` |
| Diagnostics (opt-in) | `~/Library/Application Support/LexiVoice/diagnostics/` |
| Logs | `~/Library/Logs/LexiVoice/setup.log`, `server.log`, plus `debug-events.log` when started with `--debug-log`. That log contains sentence text. |

Deleting the Application Support folder removes everything except the app itself. Development builds use the checkout's `server/.venv` but the same model folder.

## Diagnostics flags

Run each with `open -n -W build/LexiVoice.app --args …` so the app's Accessibility permission applies.

| Flag | What it does |
|---|---|
| `--self-test` | Drives the real app through playback and vocabulary, and logs `SELFTEST` lines. |
| `--probe <bundle-id>` | Runs both locators on every window. It prints counts only, and text only for the localhost test page. |
| `--dump-ax <bundle-id> [--with-text]` | Writes the AX structure. Text is written only when the front tab is an allow-listed AI host. |
| `--record <bundle-id> --seconds N` | Samples the conversation area: block kinds, lengths and paths, never text. |
| `--read-selection <bundle-id> [--set-range loc,len]` | Reads that app's current selection through Accessibility. |
| `--self-test --headless` | Self-test without showing the player or the first-launch guide. |
| `--render-guide <file.png>` | Draws the How to Use window off screen to a PNG and exits. The window is never visible. |
| `--debug-log` | Event log for end-to-end checks. |
