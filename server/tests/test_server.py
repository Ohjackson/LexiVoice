"""Server tests. Fast tests use a fake engine; `-m model` tests load real Kokoro."""
import base64
import json
import re

import numpy as np
import pytest
from fastapi.testclient import TestClient

from lexivoice_server.app import create_app
from lexivoice_server.engines import Synthesis, TTSEngine, Voice, estimate_word_timings
from lexivoice_server.engines.base import estimate_ja_word_timings
from lexivoice_server.engines.kokoro import KokoroMLX, KokoroONNX, _lang
from lexivoice_server.manager import EngineManager

TOKEN = "t0ken"
H = {"X-LexiVoice-Token": TOKEN}


class FakeEngine(TTSEngine):
    name = "fake"
    label = "Fake"
    voices = [Voice("v1", "V1", "American", "female")]
    default_voice = "v1"
    loads = 0

    def load(self):
        FakeEngine.loads += 1

    def synthesize(self, text, voice, speed):
        sr = 16000
        a = np.zeros(int(sr * 0.1 * len(text.split()) / speed), np.float32)
        return Synthesis(a, sr, estimate_word_timings(text, len(a) / sr))


class BrokenEngine(FakeEngine):
    name = "broken"

    def load(self):
        raise FileNotFoundError("model missing")


@pytest.fixture
def client():
    mgr = EngineManager(classes={"fake": FakeEngine, "broken": BrokenEngine})
    return TestClient(create_app(mgr, TOKEN, default_engine="fake"), base_url="http://127.0.0.1")


def test_requires_token(client):
    assert client.get("/health").status_code == 401
    assert client.get("/health", headers={"X-LexiVoice-Token": "nope"}).status_code == 401
    assert client.get("/health", headers=H).status_code == 200


def test_rejects_browser_origin(client):
    r = client.post("/synthesize", headers={**H, "Origin": "https://evil.example"}, json={"text": "hi"})
    assert r.status_code == 403


def test_rejects_non_loopback_host():
    mgr = EngineManager(classes={"fake": FakeEngine})
    c = TestClient(create_app(mgr, TOKEN, "fake"), base_url="http://attacker.example")
    assert c.get("/health", headers=H).status_code == 403


def test_synthesize_returns_wav_and_words(client):
    r = client.post("/synthesize", headers=H, json={"text": "Hello brave new world.", "engine": "fake"})
    assert r.status_code == 200
    assert r.content[:4] == b"RIFF"
    words = json.loads(base64.b64decode(r.headers["X-Words"]))
    assert [w["t"] for w in words] == ["Hello", "brave", "new", "world."]
    assert all(w["s"] < w["e"] for w in words)
    assert r.headers["X-Timings-Exact"] == "0"


def test_cache_hit(client):
    j = {"text": "Same sentence.", "engine": "fake"}
    assert client.post("/synthesize", headers=H, json=j).headers["X-Cached"] == "0"
    assert client.post("/synthesize", headers=H, json=j).headers["X-Cached"] == "1"


def test_engine_load_failure_is_503_and_reported(client):
    r = client.post("/synthesize", headers=H, json={"text": "x", "engine": "broken", "voice": "v1"})
    assert r.status_code == 503
    eng = {e["id"]: e for e in client.get("/engines", headers=H).json()["engines"]}
    assert eng["broken"]["status"] == "error" and "model missing" in eng["broken"]["error"]


def test_validation(client):
    assert client.post("/synthesize", headers=H, json={"text": "   ", "engine": "fake"}).status_code == 400
    assert client.post("/synthesize", headers=H, json={"text": "x" * 5000, "engine": "fake"}).status_code == 400
    assert client.post("/synthesize", headers=H, json={"text": "x", "engine": "fake", "voice": "zz"}).status_code == 400
    assert client.post("/synthesize", headers=H, json={"text": "x", "engine": "nope"}).status_code == 503


def test_residency_limit_unloads_lru():
    class A(FakeEngine):
        name = "a"

    class B(FakeEngine):
        name = "b"

    class C(FakeEngine):
        name = "c"

    m = EngineManager(classes={"a": A, "b": B, "c": C}, max_loaded=2)
    for n in "abc":
        m.synthesize("hi", n, None, 1.0)
    assert [n for n, s in m.states.items() if s.status == "ready"] == ["b", "c"]


def test_estimate_word_timings_monotonic():
    w = estimate_word_timings("one two three", 3.0)
    assert len(w) == 3 and w[0].start > 0 and w[-1].end <= 3.0
    assert all(a.end <= b.start + 1e-6 for a, b in zip(w, w[1:]))


def _no_punct(text):
    """The text the word timings must add up to: no whitespace, no punctuation."""
    return "".join(re.findall(r"\w+", text))


def assert_word_rule(text, words, duration):
    """Each word is a substring of the sentence, in order, and together they are the sentence
    without whitespace and punctuation."""
    pos = 0
    for w in words:
        i = text.find(w.text, pos)
        assert i >= 0, w.text
        pos = i + len(w.text)
    assert "".join(w.text for w in words) == _no_punct(text)
    assert all(0 <= w.start < w.end <= duration + 0.05 for w in words)
    assert all(a.end <= b.start + 1e-6 for a, b in zip(words, words[1:]))


def test_engines_lists_japanese_kokoro_voice():
    c = TestClient(create_app(EngineManager(classes={"kokoro": KokoroMLX}), TOKEN, "kokoro"), base_url="http://127.0.0.1")
    voices = {v["id"]: v for v in c.get("/engines", headers=H).json()["engines"][0]["voices"]}
    assert voices["jf_alpha"]["lang"] == "ja" and voices["jf_alpha"]["accent"] == "Japanese"
    assert voices["af_heart"]["lang"] == "en"


def test_kokoro_voice_languages():
    assert [_lang(v) for v in ("af_heart", "bf_emma", "jf_alpha", "jm_kumo")] == ["a", "b", "j", "j"]
    assert "jf_alpha" not in {v.id for v in KokoroONNX.voices}  # espeak-ng reads Japanese differently
    with pytest.raises(ValueError, match="Japanese"):
        KokoroONNX().synthesize("こんにちは。", "jf_alpha", 1.0)


@pytest.mark.parametrize(
    "text",
    [
        "その町には、古い図書館がひとつだけあった。",
        "少年は毎週土曜日になると、窓際の席に座って、知らない国の物語を読みふけった。",
        "「こんにちは」と彼は言った…。",
        "AIの時代、2026年に東京へ行った！",
        "ページをめくるたびに 外の世界の音は遠くなった",
    ],
)
def test_estimate_ja_word_timings_follow_word_rule(text):
    words = estimate_ja_word_timings(text, 4.0)
    assert len(words) > 2
    assert_word_rule(text, words, 4.0)
    assert words[0].start > 0 and words[-1].end <= 4.0


def test_estimate_ja_word_timings_splits_morphemes_and_weights_by_reading():
    words = estimate_ja_word_timings("その町には、古い図書館がひとつだけあった。", 4.0)
    assert [w.text for w in words][:4] == ["その", "町", "に", "は"]
    long, short = words[0], words[2]  # その (2 morae) vs に (1 mora)
    assert long.end - long.start > short.end - short.start
    assert words[4].start - words[3].end > 0.05  # pause at 、


def test_estimate_ja_word_timings_empty():
    assert estimate_ja_word_timings("", 1.0) == []
    assert estimate_ja_word_timings("。、！", 1.0) == []
    assert estimate_ja_word_timings("こんにちは", 0) == []


@pytest.mark.model
def test_real_kokoro_mlx_japanese():
    e = KokoroMLX()
    e.load()
    assert "j" not in e.model._pipelines  # built on the first Japanese sentence, not at start-up
    text = "木の扉を開けると、紙とインクの匂いが静かに広がる。"
    durs = {}
    for speed in (1.0, 0.5, 2.0):
        s = e.synthesize(text, "jf_alpha", speed)
        durs[speed] = len(s.audio) / s.sample_rate
        assert not s.timings_exact
        assert_word_rule(text, s.words, durs[speed])
    assert 2 < durs[1.0] < 8
    assert durs[0.5] > 1.6 * durs[1.0] and durs[2.0] < 0.65 * durs[1.0]


@pytest.mark.model
def test_real_kokoro_mlx_word_timestamps():
    from lexivoice_server.engines import KokoroMLX

    e = KokoroMLX()
    e.load()
    s = e.synthesize("The quick brown fox jumps over the lazy dog.", "af_heart", 1.0)
    assert s.timings_exact and len(s.words) == 9
    dur = len(s.audio) / s.sample_rate
    assert 1.5 < dur < 6
    assert s.words[-1].end <= dur + 0.05
    assert all(a.start <= b.start for a, b in zip(s.words, s.words[1:]))
