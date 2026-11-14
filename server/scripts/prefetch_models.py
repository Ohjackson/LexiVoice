"""Download every model needed for offline use. Run once (scripts/install.sh calls it).

    python scripts/prefetch_models.py            # Kokoro (MLX + ONNX) — default engines
    python scripts/prefetch_models.py --all      # also Pocket TTS and Qwen3-TTS 0.6B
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
    ap.add_argument("--all", action="store_true")
    a = ap.parse_args()
    from lexivoice_server.engines import KokoroMLX, KokoroONNX, PocketTTS, Qwen3TTS

    fetch_onnx()
    warm(KokoroMLX, [v.id for v in KokoroMLX.voices])  # downloads model + every voice pack
    warm(KokoroONNX, ["af_heart"])
    if a.all:
        warm(PocketTTS, [v.id for v in PocketTTS.voices])
        warm(Qwen3TTS, ["ryan"])
    print("All models cached. LexiVoice can now run offline.")


if __name__ == "__main__":
    main()
