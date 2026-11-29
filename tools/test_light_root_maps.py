#!/usr/bin/env python3
"""Guard the light PE root maps and their runtime-discovered callback roots."""
from __future__ import annotations

import json
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
UNITS = ROOT / "spikes/uewasm/dll_units"

MODULES = [
    ("engine", ROOT / "spikes/uewasm/engine_functions.json",
     ROOT / "spikes/uewasm/extra_roots.txt"),
    ("ltmsg", UNITS / "ltmsg_functions.json", UNITS / "ltmsg_extra_roots.txt"),
    ("cres", UNITS / "cres_functions.json", UNITS / "cres_extra_roots.txt"),
    ("sres", UNITS / "sres_functions.json", UNITS / "sres_extra_roots.txt"),
    ("server", UNITS / "server_functions.json", UNITS / "server_extra_roots.txt"),
    ("cshell", UNITS / "cshell_functions.json", UNITS / "cshell_extra_roots.txt"),
    ("object", UNITS / "object_functions.json", UNITS / "object_extra_roots.txt"),
]


def main() -> None:
    total = 0
    checked_extra = 0
    for name, map_path, roots_path in MODULES:
        d = json.loads(map_path.read_text())
        assert d.get("synthetic_split_roots", 0) == 0, (
            f"{name}: synthetic split roots are back"
        )
        starts = {a for a, _ in d.get("functions", [])}
        total += len(starts)

        image_base = d["image_base"]
        image_base = int(image_base, 16) if isinstance(image_base, str) else image_base
        if not roots_path.is_file():
            continue
        for line in roots_path.read_text().splitlines():
            line = line.split("#", 1)[0].strip()
            if not line:
                continue
            va = int(line, 16)
            rva = va - image_base
            assert rva in starts, f"{name}: extra root {line} is not a function start"
            checked_extra += 1

    assert total < 200_000, f"root count regressed to {total}"
    print(f"LIGHT_ROOT_MAPS_TEST_OK total_roots={total} extra_roots={checked_extra}")


if __name__ == "__main__":
    main()
