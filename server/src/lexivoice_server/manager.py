"""Engine lifecycle: lazy loading, bounded residency, serialised synthesis, audio cache."""
from __future__ import annotations

import io
import logging
import threading
import time
from collections import OrderedDict
from dataclasses import dataclass

import numpy as np
import soundfile as sf

from .engines import ENGINE_CLASSES, TTSEngine, WordTiming

log = logging.getLogger("lexivoice")

MAX_TEXT_CHARS = 1200


@dataclass
class EngineState:
    status: str = "unloaded"  # unloaded | loading | ready | error
    error: str = ""
    engine: TTSEngine | None = None
    last_used: float = 0.0


@dataclass
class SynthResult:
    wav: bytes
    words: list[WordTiming]
    timings_exact: bool
    synth_ms: int
    cached: bool
    engine: str
    voice: str


class EngineError(RuntimeError):
    pass


class EngineManager:
    def __init__(self, classes=None, max_loaded: int = 2, cache_size: int = 96):
        self.classes = classes or ENGINE_CLASSES
        self.states: dict[str, EngineState] = {n: EngineState() for n in self.classes}
        self.instances: dict[str, TTSEngine] = {n: c() for n, c in self.classes.items()}
        self.max_loaded = max_loaded
        self.cache: OrderedDict[tuple, SynthResult] = OrderedDict()
        self.cache_size = cache_size
        self.lock = threading.RLock()  # one synthesis at a time (GPU / non-thread-safe models)

    # ---- info -------------------------------------------------------------------------------
    def describe(self) -> list[dict]:
        out = []
        for n, inst in self.instances.items():
            if not self.classes[n].available():
                continue
            st = self.states[n]
            out.append(
                {
                    "id": n,
                    "label": inst.label,
                    "license": inst.license,
                    "status": st.status,
                    "error": st.error,
                    "default_voice": inst.default_voice,
                    "voices": [v.__dict__ for v in inst.voices],
                }
            )
        return out

    # ---- loading ----------------------------------------------------------------------------
    def ensure_loaded(self, name: str) -> TTSEngine:
        if name not in self.instances:
            raise EngineError(f"unknown engine '{name}'")
        with self.lock:
            st = self.states[name]
            if st.status == "ready":
                st.last_used = time.time()
                return self.instances[name]
            st.status, st.error = "loading", ""
            t0 = time.perf_counter()
            try:
                self.instances[name].load()
            except Exception as e:  # model files missing, download blocked offline, etc.
                st.status, st.error = "error", f"{type(e).__name__}: {e}"[:500]
                log.error("engine %s failed to load: %s", name, st.error)
                raise EngineError(st.error) from e
            st.status, st.last_used = "ready", time.time()
            log.info("engine %s loaded in %.1fs", name, time.perf_counter() - t0)
            self._evict(keep=name)
            return self.instances[name]

    def _evict(self, keep: str):
        loaded = [n for n, s in self.states.items() if s.status == "ready" and n != keep]
        loaded.sort(key=lambda n: self.states[n].last_used)
        while len(loaded) + 1 > self.max_loaded:
            n = loaded.pop(0)
            self.instances[n].unload()
            self.states[n].status = "unloaded"
            log.info("engine %s unloaded (residency limit)", n)

    def preload(self, name: str):
        threading.Thread(target=lambda: self._safe_load(name), daemon=True).start()

    def _safe_load(self, name):
        try:
            self.ensure_loaded(name)
        except EngineError:
            pass

    # ---- synthesis --------------------------------------------------------------------------
    def synthesize(self, text: str, engine: str, voice: str | None, speed: float) -> SynthResult:
        text = " ".join(text.split())
        if not text:
            raise ValueError("empty text")
        if len(text) > MAX_TEXT_CHARS:
            raise ValueError(f"text longer than {MAX_TEXT_CHARS} chars; send one sentence at a time")
        speed = float(min(2.0, max(0.5, speed)))
        inst = self.instances.get(engine)
        if inst is None:
            raise EngineError(f"unknown engine '{engine}'")
        voice = voice or inst.default_voice
        if voice not in {v.id for v in inst.voices}:
            raise ValueError(f"unknown voice '{voice}' for engine '{engine}'")
        key = (engine, voice, round(speed, 2), text)
        with self.lock:
            hit = self.cache.get(key)
            if hit:
                self.cache.move_to_end(key)
                return SynthResult(**{**hit.__dict__, "cached": True})
            eng = self.ensure_loaded(engine)
            t0 = time.perf_counter()
            syn = eng.synthesize(text, voice, speed)
            ms = int((time.perf_counter() - t0) * 1000)
            self.states[engine].last_used = time.time()
            res = SynthResult(_to_wav(syn.audio, syn.sample_rate), syn.words, syn.timings_exact, ms, False, engine, voice)
            self.cache[key] = res
            while len(self.cache) > self.cache_size:
                self.cache.popitem(last=False)
            return res


def _to_wav(audio: np.ndarray, sr: int) -> bytes:
    audio = np.clip(np.nan_to_num(audio.astype(np.float32)), -1.0, 1.0)
    buf = io.BytesIO()
    sf.write(buf, audio, sr, format="WAV", subtype="PCM_16")
    return buf.getvalue()
