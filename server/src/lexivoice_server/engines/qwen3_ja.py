"""Qwen3-TTS Japanese narrator (Apache-2.0) through mlx-audio.

The two voices are clones of fixed reference recordings (`assets/voices/ja/<voice>.wav` + `.txt`)
made with the Base model's in-context cloning, so every sentence keeps the same voice. The model
ignores `speed`, so the result is time-stretched with the pitch kept (WSOLA).
"""
from __future__ import annotations

from pathlib import Path

import numpy as np

from .base import Synthesis, TTSEngine, Voice, estimate_ja_word_timings

REFS = Path(__file__).resolve().parents[3] / "assets" / "voices" / "ja"


class Qwen3Japanese(TTSEngine):
    """Large optional model (~3.1 GB download, ~3.4 GB RAM). Shown only once downloaded
    (`prefetch_models.py --qwen-ja`)."""

    name = "qwen3-ja"
    label = "Qwen3-TTS Japanese narrator (MLX)"
    license = "Apache-2.0"
    voices = [
        Voice("female_calm", "Calm female narrator", "Japanese", "female", lang="ja"),
        Voice("male_calm", "Calm male narrator", "Japanese", "male", lang="ja"),
    ]
    default_voice = "female_calm"
    repo = "mlx-community/Qwen3-TTS-12Hz-1.7B-Base-8bit"
    warm_text = "準備ができました。"

    def __init__(self):
        self.model = None
        self.refs: dict[str, tuple[object, str]] = {}  # voice -> (reference audio, its transcript)

    @classmethod
    def available(cls) -> bool:
        try:
            from huggingface_hub import try_to_load_from_cache

            return isinstance(try_to_load_from_cache(cls.repo, "config.json"), str)
        except Exception:
            return False

    def load(self):
        from mlx_audio.tts.utils import load_model
        from mlx_audio.utils import load_audio

        self.model = load_model(self.repo)
        self.refs = {
            v.id: (
                load_audio(str(REFS / f"{v.id}.wav"), sample_rate=self.model.sample_rate),
                (REFS / f"{v.id}.txt").read_text(encoding="utf-8").strip(),
            )
            for v in self.voices
        }
        for v in self.voices:  # compiles the graph and caches each reference's encoded codes
            self._generate(self.warm_text, v.id)

    def unload(self):
        self.model, self.refs = None, {}
        try:
            import mlx.core as mx

            mx.clear_cache()
        except Exception:
            pass

    def _generate(self, text: str, voice: str) -> tuple[np.ndarray, int]:
        ref_audio, ref_text = self.refs[voice]
        # Cap the length (12 codec frames per second) so a runaway generation cannot ramble on:
        # a calm narrator reads well under 0.5 s per character.
        max_tokens = int(12 * max(10.0, 0.5 * len(text)))
        parts, sr = [], self.model.sample_rate
        for r in self.model.generate(
            text=text, ref_audio=ref_audio, ref_text=ref_text, lang_code="japanese", max_tokens=max_tokens
        ):
            parts.append(np.array(r.audio, dtype=np.float32).reshape(-1))
            sr = r.sample_rate
        return (np.concatenate(parts) if parts else np.zeros(0, np.float32)), sr

    def synthesize(self, text: str, voice: str, speed: float) -> Synthesis:
        a, sr = self._generate(text, voice)
        a = time_stretch(a, sr, speed)
        return Synthesis(a, sr, estimate_ja_word_timings(text, len(a) / sr), timings_exact=False)


def time_stretch(audio: np.ndarray, sr: int, speed: float) -> np.ndarray:
    """Change the tempo by `speed` (2.0 = twice as fast) and keep the pitch, using WSOLA:
    Hann-windowed frames are overlap-added at a fixed hop, each taken from near its stretched
    position where it best continues the previous frame, so pitch periods stay aligned."""
    audio = np.asarray(audio, dtype=np.float32).reshape(-1)
    if abs(speed - 1.0) < 0.01 or len(audio) == 0:
        return audio
    n = int(0.04 * sr) // 2 * 2  # 40 ms frames
    hs = n // 2  # synthesis hop (50% overlap)
    ha = hs * speed  # analysis hop
    tol = int(0.012 * sr)  # search ±12 ms, longer than one pitch period of a low voice
    out_len = int(round(len(audio) / speed))
    frames = out_len // hs + 2
    x = np.concatenate([np.zeros(tol + n, np.float32), audio, np.zeros(tol + 2 * n, np.float32)])
    off = tol + n  # index of audio[0] in x
    win = np.hanning(n + 1)[:n].astype(np.float32)  # periodic Hann: sums to 1 at 50% overlap
    y = np.zeros(frames * hs + n, np.float32)
    norm = np.zeros_like(y)
    prev = None
    for k in range(frames):
        nominal = off + int(round(k * ha)) - hs  # centre the frame on the stretched position
        nominal = min(max(nominal, tol), len(x) - n - tol)
        if prev is None:
            pos = nominal
        else:
            target = x[prev + hs : prev + hs + n]  # what would naturally follow the last frame
            region = x[nominal - tol : nominal + tol + n]
            corr = np.correlate(region, target, mode="valid")
            pos = nominal - tol + int(np.argmax(corr))
        y[k * hs : k * hs + n] += win * x[pos : pos + n]
        norm[k * hs : k * hs + n] += win
        prev = pos
    y = y[hs : hs + out_len]  # frame k covers output time (k*hs - hs): drop the lead-in half frame
    norm = norm[hs : hs + out_len]
    return y / np.maximum(norm, 1e-3)
