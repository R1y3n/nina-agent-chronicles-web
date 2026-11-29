#!/usr/bin/env python3
"""Record a runtime trap address as an extra lift root.

Usage:
    python3 tools/uewasm_add_boot_root.py 534c20

The address is matched against rt_modules[] in out_engine_v3/gen/meta.c. The
RVA is appended to the module's extra_roots.txt (engine roots are absolute VAs,
DLL roots are RVAs), then regen_dll_maps.sh / rebuild_engine_branchroots.sh
must be rerun.
"""
from __future__ import annotations

import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
META = ROOT / "spikes/uewasm/out_engine_v3/gen/meta.c"


def main() -> None:
    if len(sys.argv) != 2:
        raise SystemExit(__doc__)
    va = int(sys.argv[1], 16)
    text = META.read_text()
    modules = []
    for m in re.finditer(r'\{"([^"]+)", (0x[0-9a-f]+)ull, (0x[0-9a-f]+)ull', text):
        modules.append((m.group(1), int(m.group(2), 16)))
    hit = [m for m in modules if m[1] <= va < m[1] + int(re.search(
        rf'"{re.escape(m[0])}", 0x[0-9a-f]+ull, (0x[0-9a-f]+)ull', text).group(1), 16)]
    if len(hit) != 1:
        raise SystemExit(f"address {sys.argv[1]} matches {len(hit)} modules: {hit}")
    name, base = hit[0]
    rva = va - base
    if name == "lithtechreal.exe":
        path = ROOT / "spikes/uewasm/extra_roots.txt"
        value = f"{va:x}"
    else:
        stem = name.lower().removesuffix(".dll").removesuffix(".lto")
        path = ROOT / "spikes/uewasm/dll_units" / f"{stem}_extra_roots.txt"
        funcs = path.parent / f"{stem}_functions.json"
        image_base = int(json.loads(funcs.read_text())["image_base"])
        value = f"{image_base + rva:x}"
    lines = path.read_text().splitlines() if path.exists() else []
    if value not in [x.strip().lower() for x in lines if not x.strip().startswith("#")]:
        lines.append(value)
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text("\n".join(lines) + "\n")
    print(f"{name}+0x{rva:x} -> {path} ({value})")


if __name__ == "__main__":
    main()
