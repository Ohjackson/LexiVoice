"""Engine adapter contract. Every TTS backend implements `TTSEngine`."""
from __future__ import annotations

from dataclasses import dataclass, field

import numpy as np


@dataclass(frozen=True)
class Voice:
    id: str  # engine-local id, e.g. "af_heart"
    name: str  # display name
    accent: str  # "American", "British", ...
    gender: str  # "female" | "male" | "unknown"
    note: str = ""
    lang: str = "en"  # "en" | "ja": the language this voice reads


@dataclass
class WordTiming:
    text: str
    start: float  # seconds from start of audio
    end: float


@dataclass
class Synthesis:
    audio: np.ndarray  # float32 mono, -1..1
    sample_rate: int
    words: list[WordTiming] = field(default_factory=list)
    timings_exact: bool = False  # True when timings come from the model, not estimated


class TTSEngine:
    """Base class. Subclasses must set `name`, `voices`, and implement `load`/`synthesize`.

    Implementations are NOT required to be thread-safe; the server serialises calls per engine.
    """

    name: str = "base"
    label: str = "Base"
    license: str = ""
    voices: list[Voice] = []
    default_voice: str = ""

    @classmethod
    def available(cls) -> bool:
        """Whether this engine can run here (its package is installed and its model is on disk).
        Unavailable engines are hidden from the app."""
        return True

    def load(self) -> None:  # pragma: no cover - interface
        raise NotImplementedError

    def synthesize(self, text: str, voice: str, speed: float) -> Synthesis:  # pragma: no cover
        raise NotImplementedError

    def unload(self) -> None:
        """Release model memory. Default: drop attributes and let GC reclaim."""


def estimate_word_timings(text: str, duration: float) -> list[WordTiming]:
    """Fallback for engines without alignment: spread words by character weight.

    Leading/trailing silence is approximated as 4% each side. Clearly marked as estimated
    (`timings_exact=False`) so the UI can treat them as approximate.
    """
    words = text.split()
    if not words or duration <= 0:
        return []
    pad = duration * 0.04
    span = max(0.0, duration - 2 * pad)
    weights = [len(w) + 1.5 for w in words]  # +1.5 approximates the inter-word gap
    total = sum(weights)
    t = pad
    out = []
    for w, wt in zip(words, weights):
        d = span * wt / total
        out.append(WordTiming(w, round(t, 3), round(t + d, 3)))
        t += d
    return out
