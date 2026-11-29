#!/usr/bin/env python3
"""Browser-free check for the single gzip WASM loader artifact."""
from __future__ import annotations

import gzip
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent
TOOL = ROOT / "make_wasm_gz.py"


def main() -> int:
    with tempfile.TemporaryDirectory(prefix="nina-wasm-gz-test-") as tmp:
        web = Path(tmp)
        expected = b"\x00asm\x01\x00\x00\x00" + (b"0123456789" * 16) + (b"xyz" * 32)
        split = 40
        (web / "game.wasm.0").write_bytes(expected[:split])
        (web / "game.wasm.1").write_bytes(expected[split:])
        r = subprocess.run([sys.executable, str(TOOL), "--web", str(web)],
                           text=True, capture_output=True)
        if r.returncode:
            print(r.stdout + r.stderr)
            return 1
        gz_path = web / "game.wasm.gz"
        actual = gzip.decompress(gz_path.read_bytes())
        assert actual == expected, "gzip output did not match concatenated parts"
        assert actual[:4] == b"\x00asm", "missing WASM magic"
        assert "WASM_GZ_OK parts=2" in r.stdout, r.stdout
    print("WASM_GZ_TEST_OK")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
