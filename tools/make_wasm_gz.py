#!/usr/bin/env python3
"""Stream the compiled WASM parts into one gzip-encoded application/wasm file.

Browser streaming compile prefers a single response: it avoids fetching 17
separate objects and avoids constructing a 425 MB ArrayBuffer in the worker.
This tool never materialises the uncompressed module on disk; it concatenates
the numeric `game.wasm.N` parts straight into one gzip member.
"""
from __future__ import annotations

import argparse
import gzip
import os
import re
import tempfile
from pathlib import Path


def wasm_parts(web: Path) -> list[Path]:
    direct = web / "game.wasm"
    if direct.is_file():
        return [direct]
    parts = [p for p in web.iterdir()
             if re.fullmatch(r"game\.wasm\.\d+", p.name)]
    return sorted(parts, key=lambda p: int(p.name.rsplit(".", 1)[1]))


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--web", type=Path, required=True, help="generated web directory")
    ap.add_argument("--out", type=Path, help="output .gz (default: <web>/game.wasm.gz)")
    ap.add_argument("--level", type=int, default=6, help="gzip level (default: 6)")
    a = ap.parse_args()

    web = a.web.resolve()
    out = (a.out or web / "game.wasm.gz").resolve()
    parts = wasm_parts(web)
    if not parts:
        raise SystemExit(f"no game.wasm or game.wasm.N parts in {web}")

    out.parent.mkdir(parents=True, exist_ok=True)
    fd, tmp_name = tempfile.mkstemp(prefix=".game.wasm.gz.", dir=str(out.parent))
    os.close(fd)
    tmp = Path(tmp_name)
    total = 0
    try:
        with tmp.open("wb") as raw:
            with gzip.GzipFile(filename="", mode="wb", compresslevel=a.level,
                               mtime=0, fileobj=raw) as gz:
                with parts[0].open("rb") as first:
                    magic = first.read(4)
                    if magic != b"\x00asm":
                        raise SystemExit(f"bad WASM magic in {parts[0]}: {magic!r}")
                    gz.write(magic)
                    total += len(magic)
                    while True:
                        chunk = first.read(1024 * 1024)
                        if not chunk:
                            break
                        gz.write(chunk)
                        total += len(chunk)
                for part in parts[1:]:
                    with part.open("rb") as src:
                        while True:
                            chunk = src.read(1024 * 1024)
                            if not chunk:
                                break
                            gz.write(chunk)
                            total += len(chunk)
        os.replace(tmp, out)
    finally:
        if tmp.exists():
            tmp.unlink()

    compressed = out.stat().st_size
    print(f"WASM_GZ_OK parts={len(parts)} bytes={total} gz={compressed} "
          f"ratio={compressed / max(total, 1):.3f} path={out}")


if __name__ == "__main__":
    main()
