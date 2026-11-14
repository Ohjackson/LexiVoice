"""Kokoro-82M adapters (Apache-2.0 weights by hexgrad).

* `KokoroMLX`  – MLX (Metal GPU) via mlx-audio (MIT). Gives model-derived word timestamps.
* `KokoroONNX` – ONNX Runtime CPU via kokoro-onnx (MIT). Fallback; timings estimated.
"""
from __future__ import annotations

import os
from pathlib import Path

import numpy as np

from .base import Synthesis, TTSEngine, Voice, WordTiming, estimate_word_timings

# Grades from hexgrad/Kokoro-82M VOICES.md (target quality / training duration).
KOKORO_VOICES = [
    Voice("af_heart", "Heart", "American", "female", "grade A"),
    Voice("af_bella", "Bella", "American", "female", "grade A-"),
    Voice("af_nicole", "Nicole", "American", "female", "grade B-, soft"),
    Voice("af_aoede", "Aoede", "American", "female", "grade C+"),
    Voice("af_kore", "Kore", "American", "female", "grade C+"),
    Voice("af_sarah", "Sarah", "American", "female", "grade C+"),
    Voice("am_fenrir", "Fenrir", "American", "male", "grade C+"),
    Voice("am_michael", "Michael", "American", "male", "grade C+"),
    Voice("am_puck", "Puck", "American", "male", "grade C+"),
    Voice("bf_emma", "Emma", "British", "female", "grade B-"),
    Voice("bf_isabella", "Isabella", "British", "female", "grade C"),
    Voice("bm_george", "George", "British", "male", "grade C"),
    Voice("bm_fable", "Fable", "British", "male", "grade C"),
]


def configure_espeak() -> None:
    """misaki's out-of-vocabulary fallback uses espeak-ng. espeak-ng silently truncates data
    paths longer than ~160 chars and then calls exit(), killing the server. Use the copy bundled
    in the Python environment when its path is short enough (the normal app install), otherwise a
    system install (Homebrew) or the paths given in LEXIVOICE_ESPEAK_LIB / LEXIVOICE_ESPEAK_DATA."""
    import espeakng_loader

    override = (os.environ.get("LEXIVOICE_ESPEAK_LIB"), os.environ.get("LEXIVOICE_ESPEAK_DATA"))
    candidates = [override]
    if len(espeakng_loader.get_data_path()) <= 150:
        return  # bundled copy works as is
    candidates += [
        ("/opt/homebrew/lib/libespeak-ng.dylib", "/opt/homebrew/share/espeak-ng-data"),
        ("/usr/local/lib/libespeak-ng.dylib", "/usr/local/share/espeak-ng-data"),
    ]
    for lib, data in candidates:
        if lib and data and Path(lib).exists() and (Path(data) / "phontab").exists():
            espeakng_loader.get_library_path = lambda lib=lib: lib
            espeakng_loader.get_data_path = lambda data=data: data
            return
    raise RuntimeError("espeak-ng data path is too long; move the app data to a shorter path")


def _lang(voice: str) -> str:
    return "b" if voice.startswith("b") else "a"


class KokoroMLX(TTSEngine):
    name = "kokoro"
    label = "Kokoro 82M (MLX, GPU)"
    license = "Apache-2.0 weights (hexgrad); mlx-audio MIT"
    voices = KOKORO_VOICES
    default_voice = "af_heart"
    repo = "mlx-community/Kokoro-82M-bf16"

    def __init__(self):
        self.model = None

    def load(self):
        configure_espeak()
        from mlx_audio.tts.utils import load_model

        self.model = load_model(self.repo)
        # Warm up both pipelines so the first real sentence is fast.
        for v in ("af_heart", "bf_emma"):
            self.synthesize("Ready.", v, 1.0)

    def unload(self):
        self.model = None

    def synthesize(self, text: str, voice: str, speed: float) -> Synthesis:
        pipeline = self.model._get_pipeline(_lang(voice))
        parts, words, offset = [], [], 0.0
        sr = 24000
        # split_pattern=None: the client already sends one sentence at a time.
        for r in pipeline(text, voice=voice, speed=speed, split_pattern=None):
            if r.audio is None:
                continue
            a = np.array(r.audio, dtype=np.float32).reshape(-1)
            for t in r.tokens or []:
                st, et = getattr(t, "start_ts", None), getattr(t, "end_ts", None)
                if st is None or et is None or not t.text.strip():
                    continue
                if not any(c.isalnum() for c in t.text):
                    continue  # punctuation tokens are not highlighted
                words.append(WordTiming(t.text, round(offset + st, 3), round(offset + et, 3)))
            parts.append(a)
            offset += len(a) / sr
        if not parts:
            return Synthesis(np.zeros(0, np.float32), sr)
        audio = np.concatenate(parts)
        exact = bool(words)
        if not words:
            words = estimate_word_timings(text, len(audio) / sr)
        return Synthesis(audio, sr, words, timings_exact=exact)


class KokoroONNX(TTSEngine):
    name = "kokoro-onnx"
    label = "Kokoro 82M (ONNX, CPU)"
    license = "Apache-2.0 weights (hexgrad); kokoro-onnx MIT"
    voices = KOKORO_VOICES
    default_voice = "af_heart"

    def __init__(self, model_dir: Path | None = None):
        self.model_dir = model_dir or Path(
            os.environ.get("LEXIVOICE_MODELS", Path.home() / "Library/Application Support/LexiVoice/models")
        )
        self.k = None

    @classmethod
    def available(cls) -> bool:
        import importlib.util

        d = Path(os.environ.get("LEXIVOICE_MODELS", Path.home() / "Library/Application Support/LexiVoice/models"))
        return importlib.util.find_spec("kokoro_onnx") is not None and (d / "kokoro-v1.0.onnx").exists()

    def load(self):
        from kokoro_onnx import Kokoro

        m, v = self.model_dir / "kokoro-v1.0.onnx", self.model_dir / "voices-v1.0.bin"
        if not m.exists() or not v.exists():
            raise FileNotFoundError(f"Kokoro ONNX files missing in {self.model_dir}; run scripts/install.sh")
        self.k = Kokoro(str(m), str(v))

    def unload(self):
        self.k = None

    def synthesize(self, text: str, voice: str, speed: float) -> Synthesis:
        lang = "en-gb" if voice.startswith("b") else "en-us"
        a, sr = self.k.create(text, voice=voice, speed=speed, lang=lang)
        a = np.asarray(a, dtype=np.float32)
        return Synthesis(a, sr, estimate_word_timings(text, len(a) / sr), timings_exact=False)
