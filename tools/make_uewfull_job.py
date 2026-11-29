#!/usr/bin/env python3
"""Build one uewrecomp job for the engine plus every Nina game DLL.

The engine has no static import for its plugins (it loads them with
LoadLibrary), so the main job's `search` path alone does not put them in the
linked image. `extra` adds the plugin PE files as modules 1..N. Each module
gets its own externally validated root set; otherwise `external_only` would
lift zero functions for the DLLs.
"""
from __future__ import annotations

import argparse
import json
from pathlib import Path

DLLS = [
    ("ltmsg.dll", "Nina Agent Chronicles/ltmsg.dll", "nina_web/spikes/uewasm/dll_units/ltmsg_functions.json"),
    ("cres.dll", "NINA/CRES.DLL", "nina_web/spikes/uewasm/dll_units/cres_functions.json"),
    ("sres.dll", "NINA/SRES.DLL", "nina_web/spikes/uewasm/dll_units/sres_functions.json"),
    ("server.dll", "nina_linux_runtest/server.dll", "nina_web/spikes/uewasm/dll_units/server_functions.json"),
    ("cshell.dll", "NINA/CSHELL.DLL", "nina_web/spikes/uewasm/dll_units/cshell_functions.json"),
    ("object.lto", "NINA/OBJECT.LTO", "nina_web/spikes/uewasm/dll_units/object_functions.json"),
]


def parse_args() -> argparse.Namespace:
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--root", type=Path, required=True, help="/home/hp/proj/git/nina")
    ap.add_argument("--functions", type=Path, required=True, help="engine_functions.json")
    ap.add_argument("--exe", type=Path, required=True, help="lithtechreal.exe")
    ap.add_argument("--out", type=Path, required=True, help="recompile output dir")
    ap.add_argument("--uewasm", type=Path, required=True, help="vendor/UEWASM")
    ap.add_argument("--mem-mb", type=int, default=256)
    return ap.parse_args()


def main() -> None:
    a = parse_args()
    root = a.root.resolve()
    engine = json.loads(a.functions.read_text())
    external = {"0": engine["functions"]}
    patches = {"0": engine["startup_patches"]}
    extra: list[str] = []
    for idx, (name, pe_rel, funcs_rel) in enumerate(DLLS, 1):
        pe = root / pe_rel
        if not pe.is_file():
            raise SystemExit(f"missing DLL: {pe}")
        src = json.loads((root / funcs_rel).read_text())
        external[name] = src["functions"]
        external[str(idx)] = src["functions"]
        patches[name] = src.get("startup_patches", [])
        patches[str(idx)] = src.get("startup_patches", [])
        extra.append(str(pe.resolve()))
    job = {
        "exe": str(a.exe.resolve()),
        "out": str(a.out.resolve()),
        "mem_mb": a.mem_mb,
        "search": [str((root / "nina_linux_runtest").resolve())],
        "extra": extra,
        "system_dlls": False,
        "runtime": str((a.uewasm / "runtime").resolve()),
        "stdcall_cache": str((a.uewasm / "assets" / "stdcall32.json").resolve()),
        "external_only": True,
        "startup_patches_are_rva": True,
        "external_functions": external,
        "startup_patches": patches,
    }
    print(json.dumps(job, indent=2))


if __name__ == "__main__":
    main()
