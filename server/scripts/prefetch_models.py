"""Download the models needed for offline use. The app runs this once on first launch.

    python scripts/prefetch_models.py            # Kokoro on MLX (default engine, English and Japanese voices)
    python scripts/prefetch_models.py --onnx     # + Kokoro ONNX CPU fallback (needs the "onnx" extra)
    python scripts/prefetch_models.py --qwen     # + Qwen3-TTS 0.6B (~1.2 GB)
    python scripts/prefetch_models.py --qwen-ja  # + Qwen3-TTS Japanese narrator, 1.7B (~3.1 GB)
    python scripts/prefetch_models.py --all      # everything, including Pocket TTS ("pocket" extra)

Progress lines start with "PROGRESS <done>/<total> <label>" for the app's setup screen.
"""
import argparse
import os
import sys
import urllib.request
from pathlib import Path

MODELS = Path(os.environ.get("LEXIVOICE_MODELS", Path.home() / "Library/Application Support/LexiVoice/models"))
ONNX = {
    "kokoro-v1.0.onnx": "7d5df8ecf7d4b1878015a32686053fd0eebe2bc377234608764cc0ef3636a6c5",
    "voices-v1.0.bin": "bca610b8308e8d99f32e6fe4197e7ec01679264efed0cac9140fe9c29f1fbf7d",
}
ONNX_BASE = "https://github.com/thewh1teagle/kokoro-onnx/releases/download/model-files-v1.0/"


def sha256(p: Path) -> str:
    import hashlib

    h = hashlib.sha256()
    with open(p, "rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def fetch_onnx():
    MODELS.mkdir(parents=True, exist_ok=True)
    for name, digest in ONNX.items():
        dest = MODELS / name
        if dest.exists() and sha256(dest) == digest:
            print(f"ok      {name}")
            continue
        print(f"fetch   {name}")
        urllib.request.urlretrieve(ONNX_BASE + name, dest)
        if sha256(dest) != digest:
            dest.unlink()
            sys.exit(f"checksum mismatch for {name}")


def warm(engine_cls, voices):
    e = engine_cls()
    e.load()
    for v in voices:
        e.synthesize("Ready to read.", v, 1.0)
    print(f"ok      {engine_cls.__name__}")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--onnx", action="store_true")
    ap.add_argument("--qwen", action="store_true")
    ap.add_argument("--qwen-ja", action="store_true")
    ap.add_argument("--all", action="store_true")
    a = ap.parse_args()
    from lexivoice_server.engines import KokoroMLX, KokoroONNX, PocketTTS, Qwen3TTS

    voices = [v.id for v in KokoroMLX.voices]
    steps = [("Kokoro voice model", lambda: warm(KokoroMLX, voices[:1]))]
    steps += [(f"Voice {v}", (lambda v=v: warm_voice(v))) for v in voices[1:]]
    if a.onnx or a.all:
        steps += [("Kokoro ONNX fallback", lambda: (fetch_onnx(), warm(KokoroONNX, ["af_heart"])))]
    if a.qwen or a.all:
        steps += [("Qwen3-TTS 0.6B", lambda: warm(Qwen3TTS, ["ryan"]))]
    if a.qwen_ja or a.all:
        steps += qwen_ja_steps()
    if a.all:
        steps += [("Pocket TTS", lambda: warm(PocketTTS, [v.id for v in PocketTTS.voices]))]
    for i, (label, fn) in enumerate(steps):
        print(f"PROGRESS {i}/{len(steps)} {label}", flush=True)
        fn()
    print(f"PROGRESS {len(steps)}/{len(steps)} done", flush=True)
    print("All models cached. LexiVoice can now run offline.")


_mlx = None


def warm_voice(v):
    """Downloads one more Kokoro voice pack, reusing the loaded model. A Japanese voice also builds
    the Japanese pipeline once, so its dictionaries are loaded before the first offline run."""
    global _mlx
    from lexivoice_server.engines import KokoroMLX

    if _mlx is None:
        _mlx = KokoroMLX()
        _mlx.load()
    _mlx.synthesize("準備ができました。" if v.startswith("j") else "Ready.", v, 1.0)


def qwen_ja_steps():
    """Japanese narrator (optional, large): download the model, then load it. Loading reads one
    Japanese sentence with each voice, so the first request in the app does not wait for compilation."""
    from lexivoice_server.engines.qwen3_ja import Qwen3Japanese

    def download():
        from huggingface_hub import snapshot_download

        snapshot_download(Qwen3Japanese.repo)
        print("ok      Qwen3Japanese download")

    return [
        ("Qwen3-TTS Japanese narrator model (3.1 GB)", download),
        ("Japanese narrator voices", lambda: warm(Qwen3Japanese, [])),
    ]


if __name__ == "__main__":
    main()
