"""Engine adapter contract. Every TTS backend implements `TTSEngine`."""
from __future__ import annotations

import re
from dataclasses import dataclass, field
from functools import lru_cache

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


# Japanese ------------------------------------------------------------------------------------
_SMALL_KANA = set("ァィゥェォャュョヮぁぃぅぇぉゃゅょゎ")  # merge with the preceding kana (no own mora)
_PAUSE_MARKS = set("、，,・…‥：:；;")  # audible pause inside a sentence
_WORD = re.compile(r"\w+")  # one highlightable run: letters, digits, kana, kanji (no punctuation)


@lru_cache(maxsize=1)
def _ja_tagger():
    from fugashi import Tagger  # unidic-lite dictionary

    return Tagger()


def _morae(kana: str) -> int:
    return sum(1 for c in kana if c not in _SMALL_KANA)


def estimate_ja_word_timings(text: str, duration: float) -> list[WordTiming]:
    """Japanese has no spaces: split into morphemes (fugashi + unidic-lite) and spread time by the
    number of morae in each word's reading. Punctuation is not a word; commas and similar marks
    take a short pause. Every word's text is a substring of `text`, in order, and together the
    words are `text` without whitespace and punctuation."""
    if not text.strip() or duration <= 0:
        return []
    pieces: list[tuple[str, float]] = []  # (word text, weight in morae); text "" = pause
    for node in _ja_tagger()(text):
        surface = node.surface
        runs = _WORD.findall(surface)
        if not runs:
            if any(c in _PAUSE_MARKS for c in surface):
                pieces.append(("", 1.5))
            continue
        feature = node.feature
        kana = getattr(feature, "pron", None) or getattr(feature, "kana", None)
        total = _morae(kana) if kana and kana != "*" else 0
        chars = sum(len(r) for r in runs)
        if total <= 0:  # unknown word: kanji read ~2 morae, other characters 1
            total = sum(2 if "\u4e00" <= c <= "\u9fff" else 1 for r in runs for c in r)
        for r in runs:
            pieces.append((r, max(0.5, total * len(r) / chars)))
    while pieces and not pieces[-1][0]:
        pieces.pop()
    if not any(t for t, _ in pieces):
        return []
    pad = duration * 0.04
    span = max(0.0, duration - 2 * pad)
    total = sum(w for _, w in pieces)
    t, out = pad, []
    for word, wt in pieces:
        d = span * wt / total
        if word:
            out.append(WordTiming(word, round(t, 3), round(t + d, 3)))
        t += d
    return out
