#!/bin/sh
# Regenerate the engine lift with runtime-discovered roots, then rebuild the
# browser shell and try a short Node boot. Runtime `[trap] call to <hex>`
# addresses are appended to extra_roots.txt and this script is rerun.
set -eu
HERE=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
ROOT=$(CDPATH= cd -- "$HERE/../.." && pwd)
cd "$ROOT"

EXTRA=$(sed -e 's/#.*$//' -e '/^[[:space:]]*$/d' "$HERE/extra_roots.txt" | paste -sd, -)

LT_EXTRA_ROOTS="$EXTRA" python3 tools/uewasm_code_units.py \
  --exe ../linuxport/lt_re/lithtechreal.exe \
  --units ../linuxport/lt_re/data/code_units.txt \
  --out spikes/uewasm/engine_functions.json \
  --split-every "${SPLIT_EVERY:-0}"

python3 tools/make_uewfull_job.py \
  --root .. \
  --functions spikes/uewasm/engine_functions.json \
  --exe ../linuxport/lt_re/lithtechreal.exe \
  --out spikes/uewasm/out_engine_v3 \
  --uewasm vendor/UEWASM > spikes/uewasm/job_engine_v3.json

UEWASM_HOME=$PWD/vendor/UEWASM \
  vendor/UEWASM/rustlift/target/release/uewrecomp recompile spikes/uewasm/job_engine_v3.json

OUT_DIR="$PWD/spikes/uewasm/out_engine_v3" sh spikes/uewasm/build_engine_web.sh
OUT_DIR="$PWD/spikes/uewasm/out_engine_v3" sh spikes/uewasm/build_engine_shell.sh

echo 'UEW_ENGINE_BOOT_START'
# The harness supplies the REZ arguments and reads real game files through
# Module.uewFiles; it also keeps the concatenated WASM in the build tree.
timeout 120s node tools/run_engine_node.cjs \
  --web spikes/uewasm/out_engine_v3/web \
  --root ../nina_linux_runtest 2>&1 || true
echo 'UEW_ENGINE_BOOT_END'
