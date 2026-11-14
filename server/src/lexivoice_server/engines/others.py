"""Optional engines: Kyutai Pocket TTS and Qwen3-TTS (via mlx-audio)."""
from __future__ import annotations

import numpy as np

from .base import Synthesis, TTSEngine, Voice, estimate_word_timings


class PocketTTS(TTSEngine):
    """Kyutai Pocket TTS. Code MIT; weights CC-BY-4.0. Some preset voices derive from
    CC-BY-NC datasets (expresso/ears) – fine for personal use, not for commercial redistribution."""

    name = "pocket"
    label = "Kyutai Pocket TTS (CPU)"
    license = "MIT code; CC-BY-4.0 weights; some voices CC-BY-NC"
    voices = [
        Voice("alba", "Alba", "British (Scottish)", "female", "casual"),
        Voice("michael", "Michael", "English (VCTK)", "male"),
        Voice("anna", "Anna", "English (VCTK)", "female"),
        Voice("george", "George", "English (VCTK)", "male"),
        Voice("mary", "Mary", "English (VCTK)", "female"),
        Voice("eve", "Eve", "English (VCTK)", "female"),
        Voice("paul", "Paul", "English (VCTK)", "male"),
    ]
    default_voice = "alba"

    def __init__(self):
        self.m = None
        self.states = {}

    @classmethod
    def available(cls) -> bool:
        import importlib.util

        return importlib.util.find_spec("pocket_tts") is not None

    def load(self):
        from pocket_tts import TTSModel

        self.m = TTSModel.load_model()
        self.states = {}

    def unload(self):
        self.m, self.states = None, {}

    def synthesize(self, text: str, voice: str, speed: float) -> Synthesis:
        if voice not in self.states:
            self.states[voice] = self.m.get_state_for_audio_prompt(voice)
        a = self.m.generate_audio(self.states[voice], text).detach().cpu().numpy().astype(np.float32).reshape(-1)
        sr = self.m.sample_rate
        # Pocket TTS has no speed control; the client applies time-stretch playback rate instead.
        return Synthesis(a, sr, estimate_word_timings(text, len(a) / sr), timings_exact=False)


class Qwen3TTS(TTSEngine):
    """Qwen3-TTS CustomVoice (Apache-2.0) through mlx-audio. Large (~1.7–4 GB RAM)."""

    name = "qwen3"
    label = "Qwen3-TTS 0.6B CustomVoice (MLX)"
    license = "Apache-2.0"
    voices = [
        Voice("ryan", "Ryan", "American", "male", "preset"),
        Voice("aiden", "Aiden", "American", "male", "preset"),
    ]
    default_voice = "ryan"
    repo = "mlx-community/Qwen3-TTS-12Hz-0.6B-CustomVoice-bf16"

    def __init__(self):
        self.model = None

    @classmethod
    def available(cls) -> bool:
        # Optional large model: shown only once it has been downloaded (prefetch_models.py --qwen).
        try:
            from huggingface_hub import try_to_load_from_cache

            return isinstance(try_to_load_from_cache(cls.repo, "config.json"), str)
        except Exception:
            return False

    def load(self):
        from mlx_audio.tts.utils import load_model

        self.model = load_model(self.repo)

    def unload(self):
        self.model = None

    def synthesize(self, text: str, voice: str, speed: float) -> Synthesis:
        parts, sr = [], 24000
        for r in self.model.generate(text, voice=voice, speed=speed, lang_code="english"):
            parts.append(np.array(r.audio, dtype=np.float32).reshape(-1))
            sr = r.sample_rate
        a = np.concatenate(parts) if parts else np.zeros(0, np.float32)
        return Synthesis(a, sr, estimate_word_timings(text, len(a) / sr), timings_exact=False)
