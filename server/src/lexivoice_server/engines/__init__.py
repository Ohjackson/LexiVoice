"""Engine registry. Add a new backend by subclassing TTSEngine and listing it here."""
from .base import Synthesis, TTSEngine, Voice, WordTiming, estimate_word_timings
from .kokoro import KokoroMLX, KokoroONNX
from .others import PocketTTS, Qwen3TTS

ENGINE_CLASSES: dict[str, type[TTSEngine]] = {
    cls.name: cls for cls in (KokoroMLX, KokoroONNX, PocketTTS, Qwen3TTS)
}

__all__ = [
    "ENGINE_CLASSES",
    "Synthesis",
    "TTSEngine",
    "Voice",
    "WordTiming",
    "estimate_word_timings",
]
