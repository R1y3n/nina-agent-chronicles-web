#!/usr/bin/env python3
"""Copy a PE with .pdata disabled and supply its function roots externally."""
import json
import pathlib
import re
import sys

import pefile

src, dst, funcs_h, out, uewasm = (pathlib.Path(p) for p in sys.argv[1:6])

pe = pefile.PE(str(src))
base = pe.OPTIONAL_HEADER.ImageBase
pe.OPTIONAL_HEADER.DATA_DIRECTORY[3].VirtualAddress = 0
pe.OPTIONAL_HEADER.DATA_DIRECTORY[3].Size = 0
pe.write(str(dst))
pe.close()

addrs = sorted({int(m, 16) for m in re.findall(r"void F_([0-9a-fA-F]+)\(CPU", funcs_h.read_text())})
if not addrs:
    sys.exit("no function declarations found in funcs.h")
ranges = [[a - base, b - base] for a, b in zip(addrs, addrs[1:] + [addrs[-1] + 1])]

json.dump(
    {
        "exe": str(dst),
        "out": str(out),
        "mem_mb": 64,
        "search": [],
        "extra": [],
        "system_dlls": False,
        "runtime": str(uewasm / "runtime"),
        "stdcall_cache": str(uewasm / "assets" / "stdcall32.json"),
        # module index 0 is the main exe; these replace .pdata discovery
        "external_functions": {"0": ranges},
    },
    sys.stdout,
    indent=2,
)
print(file=sys.stdout)
