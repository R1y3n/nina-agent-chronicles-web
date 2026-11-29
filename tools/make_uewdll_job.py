#!/usr/bin/env python3
"""Build a uewrecomp job for one Nina DLL from a generated code-unit map.

Unlike the main engine, DLL code-unit maps have no data-image patch table, so
`startup_patches` is intentionally omitted. The map's function ranges are
supplied as `external_functions` for the main (index 0) module.
"""
from __future__ import annotations

import argparse
import json
from pathlib import Path


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--functions", type=Path, required=True, help="*_functions.json")
    ap.add_argument("--exe", type=Path, required=True, help="source DLL/LTO path")
    ap.add_argument("--out", type=Path, required=True, help="recompile output dir")
    ap.add_argument("--uewasm", type=Path, required=True, help="vendor/UEWASM")
    ap.add_argument("--mem-mb", type=int, default=256)
    ap.add_argument("--search", action="append", default=[], help="DLL search dir (repeatable)")
    ap.add_argument("--external-only", action="store_true", help="trust the supplied function map; skip PE auto-discovery")
    a = ap.parse_args()

    src = json.loads(a.functions.read_text())
    job = {
        "exe": str(a.exe.resolve()),
        "out": str(a.out.resolve()),
        "mem_mb": a.mem_mb,
        "search": [str(Path(p).resolve()) for p in a.search],
        "extra": [],
        "system_dlls": False,
        "runtime": str((a.uewasm / "runtime").resolve()),
        "stdcall_cache": str((a.uewasm / "assets" / "stdcall32.json").resolve()),
        "external_functions": {"0": src["functions"]},
        "startup_patches_are_rva": True,
    }
    if a.external_only:
        job["external_only"] = True
    print(json.dumps(job, indent=2))


if __name__ == "__main__":
    main()
