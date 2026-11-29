#!/usr/bin/env python3
"""Build a uewrecomp job for lithtechreal.exe from the generated code-unit map.

The PE has no usable .pdata, so function ranges and stored code-pointer sites
come from `engine_functions.json` produced by `uewasm_code_units.py`.
"""
from __future__ import annotations

import argparse
import json
from pathlib import Path


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--functions", type=Path, required=True, help="engine_functions.json")
    ap.add_argument("--exe", type=Path, required=True, help="lithtechreal.exe")
    ap.add_argument("--out", type=Path, required=True, help="recompile output dir")
    ap.add_argument("--uewasm", type=Path, required=True, help="vendor/UEWASM")
    ap.add_argument("--mem-mb", type=int, default=256)
    ap.add_argument("--search", action="append", default=[], help="DLL search dir (repeatable)")
    ap.add_argument("--no-startup-patches", action="store_true")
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
        # "0" is the main module; UEWASM also accepts the module's file name.
        "external_functions": {"0": src["functions"]},
        "startup_patches_are_rva": True,
    }
    if a.external_only:
        job["external_only"] = True
    if not a.no_startup_patches:
        job["startup_patches"] = {"0": src["startup_patches"]}
    print(json.dumps(job, indent=2))


if __name__ == "__main__":
    main()
