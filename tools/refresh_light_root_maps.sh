#!/bin/sh
# Regenerate the validated PE/DLL root maps WITHOUT synthetic 8-byte
# split roots.  The old split multiplied lifted functions from ~148k to 334k
# and inflated the browser WASM from a manageable size to 425 MB.  This script
# only rewrites JSON maps and the recompile job; it does not recompile/link.
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
cd "$ROOT"

STAMP=$(date +%Y%m%d-%H%M%S)
BACKUP="$ROOT/spikes/uewasm/rootmaps.bak-$STAMP"
mkdir -p "$BACKUP"
cp spikes/uewasm/engine_functions.json "$BACKUP/engine_functions.json"
cp spikes/uewasm/job_engine_v3.json "$BACKUP/job_engine_v3.json"
cp spikes/uewasm/dll_units/*_functions.json "$BACKUP/"
printf 'root map backup: %s\n' "$BACKUP"

EXTRA=$(sed -e 's/#.*$//' -e '/^[[:space:]]*$/d' \
  spikes/uewasm/extra_roots.txt | paste -sd, -)
LT_EXTRA_ROOTS="$EXTRA" python3 tools/uewasm_code_units.py \
  --exe ../linuxport/lt_re/lithtechreal.exe \
  --units ../linuxport/lt_re/data/code_units.txt \
  --out spikes/uewasm/engine_functions.json \
  --split-every 0

SPLIT_EVERY=0 sh spikes/uewasm/regen_dll_maps.sh

python3 tools/make_uewfull_job.py \
  --root .. \
  --functions spikes/uewasm/engine_functions.json \
  --exe ../linuxport/lt_re/lithtechreal.exe \
  --out spikes/uewasm/out_engine_v3 \
  --uewasm vendor/UEWASM > spikes/uewasm/job_engine_v3.json

python3 - <<'PY'
import json
from pathlib import Path
root = Path.cwd()
total = 0
paths = [root / "spikes/uewasm/engine_functions.json"]
paths += sorted((root / "spikes/uewasm/dll_units").glob("*_functions.json"))
for path in paths:
    d = json.loads(path.read_text())
    n = len(d.get("functions", []))
    total += n
    print(f"  {path.relative_to(root)}: {n} roots")
print(f"LIGHT_ROOT_MAPS_OK total_roots={total}")
PY
