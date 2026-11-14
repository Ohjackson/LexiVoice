"""Loopback-only HTTP API used by the macOS app.

Security model
* binds 127.0.0.1 only; never exposed on the network
* every request must carry `X-LexiVoice-Token` (random per launch, passed via env, never argv)
* requests with an `Origin` header are rejected, so web pages in a browser cannot call it
* Host header must be a loopback name (DNS-rebinding protection)
"""
from __future__ import annotations

import base64
import hmac
import json
import time

from fastapi import FastAPI, Request
from fastapi.responses import JSONResponse, Response
from pydantic import BaseModel

from . import __version__
from .manager import EngineError, EngineManager

LOOPBACK_HOSTS = {"127.0.0.1", "localhost", "[::1]"}


class SynthRequest(BaseModel):
    text: str
    engine: str = "kokoro"
    voice: str | None = None
    speed: float = 1.0


def create_app(manager: EngineManager, token: str, default_engine: str = "kokoro") -> FastAPI:
    app = FastAPI(title="LexiVoice TTS", version=__version__, docs_url=None, redoc_url=None, openapi_url=None)
    started = time.time()

    @app.middleware("http")
    async def guard(request: Request, call_next):
        if request.headers.get("origin"):
            return JSONResponse({"error": "browser origins are not allowed"}, status_code=403)
        host = request.headers.get("host", "").rsplit(":", 1)[0]
        if host not in LOOPBACK_HOSTS:
            return JSONResponse({"error": "bad host"}, status_code=403)
        supplied = request.headers.get("x-lexivoice-token", "")
        if not hmac.compare_digest(supplied, token):
            return JSONResponse({"error": "unauthorized"}, status_code=401)
        return await call_next(request)

    @app.get("/health")
    def health():
        st = manager.states[default_engine]
        return {
            "ok": True,
            "version": __version__,
            "uptime_s": round(time.time() - started, 1),
            "default_engine": default_engine,
            "default_status": st.status,
            "default_error": st.error,
        }

    @app.get("/engines")
    def engines():
        return {"engines": manager.describe(), "default_engine": default_engine}

    @app.post("/engines/{name}/load")
    def load(name: str):
        try:
            manager.ensure_loaded(name)
        except EngineError as e:
            return JSONResponse({"error": str(e)}, status_code=503)
        return {"ok": True}

    @app.post("/synthesize")
    def synthesize(req: SynthRequest):
        # Sync handler -> runs in threadpool; manager serialises access to models.
        try:
            r = manager.synthesize(req.text, req.engine, req.voice, req.speed)
        except ValueError as e:
            return JSONResponse({"error": str(e)}, status_code=400)
        except EngineError as e:
            return JSONResponse({"error": str(e)}, status_code=503)
        words = [{"t": w.text, "s": w.start, "e": w.end} for w in r.words]
        return Response(
            content=r.wav,
            media_type="audio/wav",
            headers={
                "X-Words": base64.b64encode(json.dumps(words).encode()).decode(),
                "X-Timings-Exact": "1" if r.timings_exact else "0",
                "X-Synth-Ms": str(r.synth_ms),
                "X-Cached": "1" if r.cached else "0",
                "X-Engine": r.engine,
                "X-Voice": r.voice,
            },
        )

    return app
