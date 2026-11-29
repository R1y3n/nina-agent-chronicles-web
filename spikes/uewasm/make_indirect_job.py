#!/usr/bin/env python3
"""Build a recompile job for indirect.c: patch table[0] to point at alt()."""
import json
import pathlib
import subprocess
import sys

import pefile

exe, out, uewasm = (pathlib.Path(p) for p in sys.argv[1:4])
patch = "--patch" in sys.argv[4:]

nm = subprocess.check_output(["i686-w64-mingw32-nm", "-n", str(exe)], text=True)
syms = {}
for line in nm.splitlines():
    parts = line.split()
    if len(parts) == 3:
        try:
            syms[parts[2].lstrip("_")] = int(parts[0], 16)
        except ValueError:
            pass

pe = pefile.PE(str(exe))
base = pe.OPTIONAL_HEADER.ImageBase
rva = lambda va: va - base
table, orig, alt = syms["table"], syms["orig"], syms["alt"]
off = pe.get_offset_from_rva(rva(table))
raw = exe.read_bytes()[off : off + 4]
stored = int.from_bytes(raw, "little")
if stored != orig:
    sys.exit(f"unexpected table[0]: 0x{stored:x}, expected orig 0x{orig:x}")

job = {
    "exe": str(exe),
    "out": str(out),
    "mem_mb": 64,
    "search": [],
    "extra": [],
    "system_dlls": False,
    "runtime": str(uewasm / "runtime"),
    "stdcall_cache": str(uewasm / "assets" / "stdcall32.json"),
}
if patch:
    # site is an RVA; target is an absolute guest VA stored in the image
    job["startup_patches"] = [[rva(table), alt]]
json.dump(job, sys.stdout, indent=2)
print(file=sys.stdout)
