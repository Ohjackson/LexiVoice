# LexiVoice server

Local text-to-speech server for the LexiVoice app (loopback only).

## Japanese

- Kokoro reads Japanese with `engine="kokoro"`, `voice="jf_alpha"`. `GET /engines` marks the voice with `"lang": "ja"`.
- Text goes through misaki's Japanese G2P (fugashi + unidic-lite, pyopenjtalk-plus). All of them install from wheels except unidic-lite, a pure-Python sdist, so no compiler is needed. Python is pinned to 3.12 because mojimoji only ships 3.12 wheels.
- Word timings are morphemes (fugashi), estimated from each word's reading length (`X-Timings-Exact: 0`). Every word is a substring of the sentence, in order, without punctuation.
- `scripts/prefetch_models.py` downloads the `jf_alpha` voice and builds the Japanese pipeline once; the dictionaries ship inside the packages, so Japanese then works offline.
- The ONNX fallback (`kokoro-onnx`) reads English only.
- Optional narrator voices: `engine="qwen3-ja"`, voices `female_calm` and `male_calm`. They clone the reference recordings in `assets/voices/ja/` with `mlx-community/Qwen3-TTS-12Hz-1.7B-Base-8bit` (about 3 GB). Install them with `scripts/prefetch_models.py --qwen-ja`; the engine stays hidden from `/engines` until the model is downloaded.
- Qwen3-TTS ignores its `speed` argument, so the server time-stretches the audio with pitch preserved.
