#!/usr/bin/env python3
"""Serve the extracted Web build on loopback with pthread isolation headers."""

import argparse
from functools import partial
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path


class GameHandler(SimpleHTTPRequestHandler):
    extensions_map = {**SimpleHTTPRequestHandler.extensions_map, ".wasm": "application/wasm"}

    def end_headers(self):
        self.send_header("Cross-Origin-Opener-Policy", "same-origin")
        self.send_header("Cross-Origin-Embedder-Policy", "require-corp")
        self.send_header("Cross-Origin-Resource-Policy", "same-origin")
        self.send_header("Cache-Control", "no-cache")
        super().end_headers()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--port", type=int, default=8090)
    args = parser.parse_args()
    site = Path(__file__).resolve().parent / "site"
    if not (site / "index.html").is_file():
        parser.error(f"missing Web build: {site}")
    with ThreadingHTTPServer(("127.0.0.1", args.port), partial(GameHandler, directory=str(site))) as server:
        print(f"http://127.0.0.1:{server.server_port}/play/", flush=True)
        try:
            server.serve_forever()
        except KeyboardInterrupt:
            pass


if __name__ == "__main__":
    main()
