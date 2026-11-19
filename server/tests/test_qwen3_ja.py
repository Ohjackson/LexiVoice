"""Qwen3-TTS Japanese narrator. Fast tests stub the model; `-m model` tests load the real one."""
import numpy as np
import pytest
import soundfile as sf
from fastapi.testclient import TestClient

from lexivoice_server.app import create_app
from lexivoice_server.engines import ENGINE_CLASSES
from lexivoice_server.engines.qwen3_ja import REFS, Qwen3Japanese, time_stretch
from lexivoice_server.manager import EngineManager
from test_server import TOKEN, H, assert_word_rule

SR = 24000


def _engines(monkeypatch, cached: bool):
    import huggingface_hub

    monkeypatch.setattr(huggingface_hub, "try_to_load_from_cache", lambda repo, f: "/x/config.json" if cached else None)
    c = TestClient(create_app(EngineManager(classes={"qwen3-ja": Qwen3Japanese}), TOKEN, "kokoro"), base_url="http://127.0.0.1")
    return {e["id"]: e for e in c.get("/engines", headers=H).json()["engines"]}


def test_hidden_until_model_downloaded(monkeypatch):
    assert "qwen3-ja" in ENGINE_CLASSES
    assert _engines(monkeypatch, cached=False) == {}


def test_lists_two_japanese_voices_once_downloaded(monkeypatch):
    eng = _engines(monkeypatch, cached=True)["qwen3-ja"]
    assert eng["default_voice"] == "female_calm"
    assert [(v["id"], v["gender"], v["lang"]) for v in eng["voices"]] == [
        ("female_calm", "female", "ja"),
        ("male_calm", "male", "ja"),
    ]


@pytest.mark.parametrize("voice", ["female_calm", "male_calm"])
def test_reference_voice_files(voice):
    info = sf.info(REFS / f"{voice}.wav")
    assert info.samplerate == SR and info.channels == 1 and 9 < info.duration < 11
    assert (REFS / f"{voice}.txt").read_text(encoding="utf-8").strip().endswith("広がる。")


def _tone(seconds=4.0, hz=150.0):
    t = np.arange(int(SR * seconds)) / SR
    return (0.5 * np.sin(2 * np.pi * hz * t) + 0.2 * np.sin(2 * np.pi * 3 * hz * t)).astype(np.float32)


def _pitch(a):
    seg = a[len(a) // 4 : len(a) // 4 + SR // 2]
    return np.fft.rfftfreq(len(seg), 1 / SR)[np.argmax(np.abs(np.fft.rfft(seg)))]


@pytest.mark.parametrize("speed", [0.5, 0.75, 1.5, 2.0])
def test_time_stretch_changes_length_keeps_pitch(speed):
    x = _tone()
    y = time_stretch(x, SR, speed)
    assert abs(len(y) - len(x) / speed) <= 1
    assert abs(_pitch(y) - 150.0) <= 2.0
    rms = lambda a: float(np.sqrt(np.mean(a[len(a) // 4 : -len(a) // 4] ** 2)))
    assert abs(rms(y) - rms(x)) < 0.05 * rms(x)


def test_time_stretch_identity_and_empty():
    x = _tone(1.0)
    assert np.array_equal(time_stretch(x, SR, 1.0), x)
    assert len(time_stretch(np.zeros(0, np.float32), SR, 1.5)) == 0


class _Result:
    def __init__(self, audio):
        self.audio, self.sample_rate = audio, SR


class _StubModel:
    sample_rate = SR

    def __init__(self):
        self.calls = []

    def generate(self, **kw):
        self.calls.append(kw)
        a = _tone(2.0)
        yield _Result(a[: SR])  # mlx-audio yields one sentence in several chunks
        yield _Result(a[SR:])


def test_synthesize_clones_reference_and_stretches():
    e = Qwen3Japanese()
    e.model = _StubModel()
    e.refs = {"female_calm": ("REF_AUDIO", "参考。"), "male_calm": ("REF_M", "参考。")}
    text = "木の扉を開けると、紙とインクの匂いが静かに広がる。"
    s = e.synthesize(text, "male_calm", 0.75)
    kw = e.model.calls[-1]
    assert kw["ref_audio"] == "REF_M" and kw["ref_text"] == "参考。" and kw["lang_code"] == "japanese"
    assert "speed" not in kw  # the model ignores it; the server stretches instead
    dur = len(s.audio) / s.sample_rate
    assert abs(dur - 2.0 / 0.75) < 0.01
    assert not s.timings_exact
    assert_word_rule(text, s.words, dur)


# ---- real model ---------------------------------------------------------------------------------
SENTENCES = [
    "雨は夜明け前にやんだ。",
    "彼女は古いトランクを開け、色あせた手紙の束をそっと取り出した。",
]


@pytest.fixture(scope="module")
def real_engine():
    if not Qwen3Japanese.available():
        pytest.skip("Qwen3 Japanese model not downloaded (prefetch_models.py --qwen-ja)")
    e = Qwen3Japanese()
    e.load()
    yield e
    e.unload()


@pytest.mark.model
@pytest.mark.parametrize("voice", ["female_calm", "male_calm"])
def test_real_qwen3_ja_voices(real_engine, voice):
    for text in SENTENCES:
        s = real_engine.synthesize(text, voice, 1.0)
        dur = len(s.audio) / s.sample_rate
        assert s.sample_rate == SR and 0.5 < dur < 0.5 * len(text) + 3
        assert np.isfinite(s.audio).all() and np.abs(s.audio).max() > 0.05
        assert_word_rule(text, s.words, dur)


@pytest.mark.model
def test_real_qwen3_ja_speed_stretches(real_engine):
    text = SENTENCES[1]
    s = real_engine.synthesize(text, "female_calm", 0.75)
    f = real_engine.synthesize(text, "female_calm", 1.5)
    # Each call samples a new reading, so compare against a generous band, not an exact ratio.
    assert len(s.audio) / SR > 1.4 * len(f.audio) / SR
