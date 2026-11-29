#!/usr/bin/env python3
"""Serve the in-scope Nina tree with CORS, byte ranges, and COOP/COEP.

Use one instance on port 8081 for both the web shell and the REZ.  COOP/COEP
are required for the SharedArrayBuffer input ring; the shell defaults its REZ
URL to the same origin, so the old second port is only needed by an explicit
?rez= override.

    python3 tools/serve_assets.py --directory /home/hp/proj/git/nina --port 8081
"""
from __future__ import annotations

import argparse
import os
import re
from functools import partial
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import unquote


class CorsHandler(SimpleHTTPRequestHandler):
    """CORS + byte-range support so browser spikes can lazy-read large REZ payloads."""

    range_re = re.compile(r"bytes=(\d*)-(\d*)")

    def request_path(self) -> str:
        return unquote(self.path.split("?", 1)[0])

    def guess_type(self, path: str) -> str:
        # game.wasm.gz is already compressed and must still be announced as
        # application/wasm so fetch() decompresses it into streaming compile.
        if path.endswith(".wasm.gz"):
            return "application/wasm"
        if path.endswith(".wasm"):
            return "application/wasm"
        return super().guess_type(path)

    def end_headers(self) -> None:
        if self.request_path().endswith(".gz"):
            self.send_header("Content-Encoding", "gzip")
            self.send_header("Vary", "Accept-Encoding")
        self.send_header("Access-Control-Allow-Origin", "*")
        self.send_header("Access-Control-Allow-Headers", "Range")
        self.send_header("Access-Control-Expose-Headers", "Accept-Ranges, Content-Range, Content-Length")
        self.send_header("Accept-Ranges", "bytes")
        self.send_header("Cross-Origin-Opener-Policy", "same-origin")
        self.send_header("Cross-Origin-Embedder-Policy", "require-corp")
        self.send_header("Cross-Origin-Resource-Policy", "cross-origin")
        super().end_headers()

    def do_GET(self) -> None:
        rng = self.headers.get("Range")
        m = self.range_re.fullmatch(rng.strip()) if rng else None
        if not m:
            super().do_GET()
            return

        path = self.translate_path(self.path)
        if os.path.isdir(path):
            super().do_GET()
            return
        try:
            size = os.path.getsize(path)
            with open(path, "rb") as f:
                if m.group(1):
                    start = int(m.group(1))
                    end = int(m.group(2)) if m.group(2) else size - 1
                else:
                    # suffix range, e.g. bytes=-1024
                    if not m.group(2):
                        self.send_error(416, "Invalid Range")
                        return
                    start = max(0, size - int(m.group(2)))
                    end = size - 1
                if start >= size or start > end:
                    self.send_header("Content-Range", f"bytes */{size}")
                    self.send_error(416, "Range Not Satisfiable")
                    return
                end = min(end, size - 1)
                f.seek(start)
                data = f.read(end - start + 1)
        except (OSError, ValueError):
            super().do_GET()
            return

        self.send_response(206)
        self.send_header("Content-Type", self.guess_type(path))
        self.send_header("Content-Range", f"bytes {start}-{end}/{size}")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--directory", required=True)
    ap.add_argument("--port", type=int, default=8082)
    ap.add_argument("--bind", default="127.0.0.1")
    a = ap.parse_args()
    handler = partial(CorsHandler, directory=a.directory)
    with ThreadingHTTPServer((a.bind, a.port), handler) as httpd:
        print(f"serving {a.directory} at http://{a.bind}:{a.port}/", flush=True)
        httpd.serve_forever()


if __name__ == "__main__":
    main()
