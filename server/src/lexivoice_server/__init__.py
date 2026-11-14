"""LexiVoice local TTS server."""
from __future__ import annotations

__version__ = "0.1.0"


def main(argv: list[str] | None = None) -> None:
    import argparse
    import logging
    import os
    import secrets
    import socket
    import sys
    import threading
    import time

    import uvicorn

    from .app import create_app
    from .manager import EngineManager

    p = argparse.ArgumentParser(prog="lexivoice-server")
    p.add_argument("--port", type=int, default=0, help="0 = pick a free loopback port")
    p.add_argument("--engine", default=os.environ.get("LEXIVOICE_ENGINE", "kokoro"))
    p.add_argument("--parent-pid", type=int, default=0, help="exit when this process disappears")
    p.add_argument("--no-preload", action="store_true")
    a = p.parse_args(argv)

    logging.basicConfig(level=logging.INFO, format="%(asctime)s %(levelname)s %(name)s: %(message)s", stream=sys.stderr)
    token = os.environ.get("LEXIVOICE_TOKEN") or secrets.token_urlsafe(24)

    sock = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    sock.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    sock.bind(("127.0.0.1", a.port))
    port = sock.getsockname()[1]

    mgr = EngineManager()
    if not a.no_preload:
        mgr.preload(a.engine)

    if a.parent_pid:
        def watchdog():
            while True:
                time.sleep(2)
                try:
                    os.kill(a.parent_pid, 0)
                except ProcessLookupError:
                    logging.getLogger("lexivoice").info("parent %s gone; exiting", a.parent_pid)
                    os._exit(0)

        threading.Thread(target=watchdog, daemon=True).start()

    app = create_app(mgr, token, default_engine=a.engine)
    # The parent reads this single line to learn the port. Token is not printed when supplied by env.
    print(f"LEXIVOICE_READY port={port}" + ("" if os.environ.get("LEXIVOICE_TOKEN") else f" token={token}"), flush=True)
    server = uvicorn.Server(uvicorn.Config(app, log_level="warning", access_log=False))
    server.run(sockets=[sock])
