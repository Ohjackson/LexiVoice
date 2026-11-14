"""Reproducible local English TTS benchmark.

Usage (from LexiVoice/server):
    uv run python ../bench/bench.py all            # run every engine in its own process
    uv run python ../bench/bench.py run kokoro_onnx af_heart
    uv run python ../bench/bench.py wer            # transcribe outputs with Parakeet ASR (BENCH_ASR to override), compute WER
    uv run python ../bench/bench.py report         # print markdown table

Each engine runs in a fresh subprocess so peak RSS is measured per engine.
Outputs: bench/out/<engine>__<voice>/<n>.wav and result.json
"""
from __future__ import annotations

import json
import os
import re
import resource
import subprocess
import sys
import time
from pathlib import Path

import numpy as np
import soundfile as sf

HERE = Path(__file__).resolve().parent
OUT = HERE / "out"
MODELS = Path.home() / "Library/Application Support/LexiVoice/models"

SENTENCES = [
    "The quick brown fox jumps over the lazy dog.",
    "Could you explain why the results were so different from what we expected?",
    "In 2024, the company reported revenue of $3.5 billion, up 12% year over year.",
    "I read the book yesterday, and now I want to read its sequel.",
    "Dr. Smith lives on Elm St., near the old library.",
    "Honestly, I wasn't sure whether to laugh or cry — it was that surprising!",
    "Photosynthesis converts light energy into chemical energy stored in glucose.",
    "If you have any questions, feel free to ask; I'm happy to help.",
]

ENGINES = [
    ("kokoro_onnx", "af_heart"),
    ("kokoro_onnx", "bf_emma"),
    ("kokoro_onnx", "am_michael"),
    ("kokoro_mlx", "af_heart"),
    ("pocket", "alba"),
    ("pocket", "michael"),
    ("qwen3_06b", "ryan"),
    ("qwen3_17b", "ryan"),
]


def peak_rss_mb() -> float:
    # macOS reports ru_maxrss in bytes
    return resource.getrusage(resource.RUSAGE_SELF).ru_maxrss / 1e6


def make_engine(name: str, voice: str):
    """Return (synth(text)->(np.float32 audio, sr), load_seconds)."""
    t0 = time.perf_counter()
    if name == "kokoro_onnx":
        from kokoro_onnx import Kokoro

        k = Kokoro(str(MODELS / "kokoro-v1.0.onnx"), str(MODELS / "voices-v1.0.bin"))
        lang = "en-gb" if voice.startswith("b") else "en-us"

        def synth(t):
            a, sr = k.create(t, voice=voice, speed=1.0, lang=lang)
            return np.asarray(a, dtype=np.float32), sr

    elif name in ("kokoro_mlx", "qwen3_06b", "qwen3_17b"):
        from lexivoice_server.engines.kokoro import configure_espeak
        from mlx_audio.tts.utils import load_model

        configure_espeak()
        repo = {
            "kokoro_mlx": "mlx-community/Kokoro-82M-bf16",
            "qwen3_06b": "mlx-community/Qwen3-TTS-12Hz-0.6B-CustomVoice-bf16",
            "qwen3_17b": "mlx-community/Qwen3-TTS-12Hz-1.7B-CustomVoice-bf16",
        }[name]
        model = load_model(repo)

        def synth(t):
            kw = dict(voice=voice, speed=1.0)
            kw["lang_code"] = ("b" if voice.startswith("b") else "a") if name == "kokoro_mlx" else "english"
            parts, sr = [], 24000
            for r in model.generate(t, **kw):
                parts.append(np.array(r.audio, dtype=np.float32))
                sr = r.sample_rate
            return np.concatenate(parts), sr

    elif name == "pocket":
        from pocket_tts import TTSModel

        m = TTSModel.load_model()
        st = m.get_state_for_audio_prompt(voice)

        def synth(t):
            a = m.generate_audio(st, t)
            return a.detach().cpu().numpy().astype(np.float32).reshape(-1), m.sample_rate

    else:
        raise SystemExit(f"unknown engine {name}")
    return synth, time.perf_counter() - t0


def run(name: str, voice: str) -> dict:
    d = OUT / f"{name}__{voice}"
    d.mkdir(parents=True, exist_ok=True)
    synth, load_s = make_engine(name, voice)
    synth("Warm up.")  # exclude JIT/graph compile from per-sentence numbers
    rows = []
    for i, s in enumerate(SENTENCES):
        t0 = time.perf_counter()
        audio, sr = synth(s)
        dt = time.perf_counter() - t0
        dur = len(audio) / sr
        sf.write(d / f"{i}.wav", audio, sr)
        rows.append({"i": i, "synth_s": round(dt, 3), "audio_s": round(dur, 3), "rtf": round(dt / dur, 3)})
    res = {
        "engine": name,
        "voice": voice,
        "load_s": round(load_s, 2),
        "peak_rss_mb": round(peak_rss_mb(), 0),
        "median_synth_s": float(np.median([r["synth_s"] for r in rows])),
        "median_rtf": float(np.median([r["rtf"] for r in rows])),
        "rows": rows,
    }
    (d / "result.json").write_text(json.dumps(res, indent=2))
    return res


def norm(t: str) -> list[str]:
    t = t.lower().replace("—", " ")
    t = re.sub(r"[^a-z0-9' ]+", " ", t)
    return t.split()


def wer(ref: list[str], hyp: list[str]) -> float:
    d = np.zeros((len(ref) + 1, len(hyp) + 1), dtype=int)
    d[:, 0] = range(len(ref) + 1)
    d[0, :] = range(len(hyp) + 1)
    for i in range(1, len(ref) + 1):
        for j in range(1, len(hyp) + 1):
            d[i, j] = min(d[i - 1, j] + 1, d[i, j - 1] + 1, d[i - 1, j - 1] + (ref[i - 1] != hyp[j - 1]))
    return d[-1, -1] / max(1, len(ref))


# Whisper writes numbers/abbreviations differently from how they are spoken; score the
# spoken form so a correct reading is not counted as an error.
SPOKEN_REFS = [
    SENTENCES[0],
    SENTENCES[1],
    "in 2024 the company reported revenue of 3.5 billion up 12 year over year",
    SENTENCES[3],
    "dr smith lives on elm street near the old library",
    SENTENCES[5],
    SENTENCES[6],
    SENTENCES[7],
]


def do_wer():
    from mlx_audio.stt.utils import load_model

    stt = load_model(os.environ.get("BENCH_ASR", "mlx-community/parakeet-tdt-0.6b-v3"))
    for d in sorted(OUT.glob("*__*")):
        rj = d / "result.json"
        if not rj.exists():
            continue
        res = json.loads(rj.read_text())
        ws = []
        for r in res["rows"]:
            hyp = stt.generate(str(d / f"{r['i']}.wav")).text
            r["asr"] = hyp.strip()
            h = norm(hyp.replace("%", " ").replace("$", " ").replace("St.", "street"))
            r["wer"] = round(wer(norm(SPOKEN_REFS[r["i"]]), h), 3)
            ws.append(r["wer"])
        res["mean_wer"] = round(float(np.mean(ws)), 3)
        rj.write_text(json.dumps(res, indent=2))
        print(d.name, res["mean_wer"])


def report():
    print("| engine | voice | load s | peak RSS MB | median synth s | median RTF | mean WER |")
    print("|---|---|---|---|---|---|---|")
    for d in sorted(OUT.glob("*__*")):
        rj = d / "result.json"
        if rj.exists():
            r = json.loads(rj.read_text())
            print(f"| {r['engine']} | {r['voice']} | {r['load_s']} | {r['peak_rss_mb']:.0f} | "
                  f"{r['median_synth_s']:.3f} | {r['median_rtf']:.3f} | {r.get('mean_wer', '-')} |")


if __name__ == "__main__":
    cmd = sys.argv[1]
    if cmd == "run":
        print(json.dumps(run(sys.argv[2], sys.argv[3]))[:400])
    elif cmd == "all":
        only = set(sys.argv[2:])
        for e, v in ENGINES:
            if only and e not in only:
                continue
            print(f"== {e} {v}", flush=True)
            p = subprocess.run([sys.executable, __file__, "run", e, v], capture_output=True, text=True)
            print(p.stdout[-400:] if p.returncode == 0 else "FAILED\n" + p.stderr[-1500:], flush=True)
    elif cmd == "wer":
        do_wer()
    elif cmd == "report":
        report()
