# Limitations and backlog

## Known limitations

**Platform and capture**
- **Only windows on the current Space.**
  - macOS returns only current-Space windows through `kAXWindows`.
  - A response streaming in a window on another Space, or in a minimized window, is not seen until that window is on screen.
  - Full-screen apps work while they are the active Space.
- **Chromium does not expose DOM classes** in its default AX mode. Chrome, Edge, Brave and Arc therefore rely on the growth detector, which has these consequences:
  - A response that appears in one piece, without visible streaming, is not auto-read. Use ⌃⌥E (read selection) or Read Clipboard instead.
  - The detector infers turn boundaries from tree shape. A site that puts the prompt and the answer in the same container would be read from the prompt. That is not seen on ChatGPT, Claude or Gemini today, but it is not guaranteed.
  - Very long conversations cost more per scan. A throttle caps the CPU use, at the price of slower detection: about 0.5 s instead of 0.35 s.
- **Electron apps** (Claude desktop, Codex):
  - The real tree appears only after `AXManualAccessibility` is set, which takes about 1–2 s on first attach.
  - In large trees one full scan costs about 100 ms.
- **Site profiles are class-name based** for Safari and Electron. A redesign of chatgpt.com or claude.ai can break detection until the markers are updated in `SiteProfiles.swift`. The growth detector does not depend on markers, but it is enabled only for Chromium-based and native apps.
- **Live verification against real chatgpt.com / claude.ai responses has not been done.** Sending prompts needs your permission; see VERIFICATION.md.

**Speech**
- **Naturalness has not been rated by listeners** (no MOS). The engine was chosen by WER, latency and licence.
- **Word timings are exact only for Kokoro MLX.** The other engines use estimates proportional to characters, so the word highlight can drift by a word.
- **Text normalization is rule-based.** Cases such as "St.", "Dr.", currency, units and dates are handled for common patterns only.

**Licences**
- **Pocket TTS**: the weights are CC-BY-4.0, but some bundled voices are CC-BY-NC. Pocket is optional and not the default.
- **espeak-ng** is GPL-3. It is used for out-of-vocabulary words as a separate shared library from the `espeakng-loader` package, installed at first launch, and is not linked into the app.

**Setup**
- **Distribution.** The DMG app is signed with a development identity and not notarized. Gatekeeper blocks the first launch of a downloaded copy until the user allows it ("Open Anyway"). Accessibility permission must be granted once by the user and cannot be automated.
- **First launch needs the internet** and downloads about 1 GB (Python, packages, model and voices). There is no offline installer.
- **English and Japanese only, by script and language detection.** Short Latin-script text is assumed to be English, so a short French or Spanish phrase can still be spoken. Kanji-only text is not read, since it may be Chinese. A mixed sentence is read whole in one language (Korean with a few English words is silent; Japanese with English words uses the Japanese voice).
- **Apple Silicon only.** The default engine needs MLX.

## Prioritized backlog (macOS-wide integration)

| P | Item | Why |
|---|---|---|
| P0 | **Live test on chatgpt.com and claude.ai in Safari and Chrome.** Tune `SiteProfiles` markers and growth thresholds from `--record` traces | The only way to confirm real-site detection. Needs a user-approved test prompt |
| P0 | **Live test in Claude desktop and ChatGPT/Codex** while a reply streams in the visible window | The tree is confirmed readable, but live detection is unconfirmed |
| P0 | **Try read-on-drag by hand** in Safari, Chrome, Notes and a PDF in Preview | Verified by unit tests only so far |
| P1 | **Safari Web Extension + Chrome extension** that read the AI page's DOM and send responses to the app over native messaging | The most accurate detection on the web, and it does not depend on Accessibility class names |
| P1 | **"Generating" hint per site**, for example a Stop button visible. Feed it into `isStreamingHint` | Finishes the last sentence sooner and avoids reading a pause as the end of the response |
| P1 | **Incremental growth scans.** Re-read only the last turn's subtree once the turn is known | Brings Electron scans from about 100 ms to a few ms |
| P1 | **Native ChatGPT app (com.openai.chat)** profile and tests; the window tree has no web area | Second most common desktop AI app |
| P2 | **Onboarding: voice pick** in the How to Use guide (the guide already has the Accessibility grant, a test sentence and the shortcuts) | Smooth first run |
| P2 | **Per-site opt-in toggle for growth mode in Safari**, as a fallback when markers break | Resilience to site redesigns |
| P1 | **Notarized Developer ID build** and a GitHub release with the DMG | Removes the Gatekeeper step |
| P2 | **Launch at login (SMAppService) and auto-update** (Sparkle) | Distribution |
| P2 | **Speak the English parts of mixed sentences** | Learners often read text that mixes their language and English |
| P2 | **Vocabulary review mode**: spaced repetition, plus playing back the saved context sentence | Learning loop |
| P2 | **Pronunciation lexicon UI**: per-word overrides passed to misaki | Fix wrong readings of names and terms |
| P3 | **Engines**: an expressive voice option such as Qwen3 1.7B on demand for "slow, high quality" mode, and voice blending | Quality options |
| P3 | **Read any app** via ⌃⌥E for selected text, extended to Mail, Notes and PDFs, plus a "follow this window" mode for any allow-listed app | Beyond AI chats |
