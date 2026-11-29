#!/bin/sh
# Full Nina web rebuild: static recompile -> refresh -> WASM compile -> shell.
#
# Run this yourself with all other heavy applications closed.  It intentionally
# is NOT part of tools/smoke.sh: lifting and linking the engine takes several
# minutes and a lot of RAM/disk.  The assistant never runs this script.
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
UEW="$ROOT/vendor/UEWASM"
OUT="$ROOT/spikes/uewasm/out_engine_v3"
WEB="$OUT/web"
BIN="$UEW/rustlift/target/release"
EMSDK="$ROOT/vendor/emsdk"
NODE_BIN="$EMSDK/node/24.19.0_64bit/bin"
JOB="$ROOT/spikes/uewasm/job_engine_v3.json"
SHELL_JOB="$OUT/shell_job.json"

printf '%s\n' '============================================================' \
  'Nina full WebGL2 + PCM audio rebuild' \
  'Close other heavy applications before continuing.' \
  'This recompiles the PE binaries and links a large WASM.' \
  '============================================================'

for f in \
  "$JOB" \
  "$ROOT/spikes/uewasm/build_engine_web.sh" \
  "$ROOT/spikes/uewasm/build_engine_shell.sh" \
  "$BIN/uewrecomp" \
  "$BIN/uewbuild" \
  "$EMSDK/upstream/emscripten/emcc" \
  "$UEW/runtime/hle_nina.c" \
  "$UEW/runtime/web/uew_host.js" \
  "$ROOT/tools/bump_cache_key.py" \
  "$ROOT/tools/refresh_light_root_maps.sh" \
  "$ROOT/tools/make_wasm_gz.py"; do
  [ -e "$f" ] || { printf 'missing required file: %s\n' "$f" >&2; exit 1; }
done

export UEWASM_HOME="$UEW"
export PATH="$BIN:$NODE_BIN:$EMSDK/upstream/emscripten:$PATH"

STAMP=$(date +%Y%m%d-%H%M%S)
BACKUP="$OUT.bak-$STAMP"
cp -a "$OUT" "$BACKUP"
printf 'backup: %s\n' "$BACKUP"

printf '%s\n' '[0/9] refresh light root maps (no synthetic split roots)'
sh "$ROOT/tools/refresh_light_root_maps.sh"

printf '%s\n' '[1/9] uewrecomp recompile (PE binaries + game DLLs)'
"$BIN/uewrecomp" recompile "$JOB"

printf '%s\n' '[2/9] uewrecomp refresh (runtime + generated C)'
printf '%s\n' '[3/9] uewbuild compile (WASM + glue)'
OUT_DIR="$OUT" sh "$ROOT/spikes/uewasm/build_engine_web.sh"

printf '%s\n' '[4/9] uewbuild shell (download/page shell)'
# shell_job.json already contains exactly -rez NINA.REZ and no extra arguments.
[ -f "$SHELL_JOB" ] || { printf 'missing %s\n' "$SHELL_JOB" >&2; exit 1; }
"$BIN/uewbuild" shell "$SHELL_JOB"

printf '%s\n' '[5/9] stream-compress WASM into one game.wasm.gz'
python3 "$ROOT/tools/make_wasm_gz.py" --web "$WEB"

printf '%s\n' '[6/9] patch generated shell (worker, SAB input, pacing, canvas)'
mkdir -p "$OUT/pristine"
cp "$WEB/game.js" "$OUT/pristine/game.js.$STAMP"
cp "$WEB/index.html" "$OUT/pristine/index.html.$STAMP"
GLUE_SRC="$OUT/pristine/game.js.$STAMP" \
PAGE_SRC="$OUT/pristine/index.html.$STAMP" \
OUT_DIR="$OUT" sh "$ROOT/spikes/uewasm/build_engine_shell.sh"

printf '%s\n' '[7/9] bump IndexedDB compiled-module cache key'
python3 "$ROOT/tools/bump_cache_key.py" "$ROOT/app/nina_worker.js"

printf '%s\n' '[8/9] regenerate vendored patch and run browser-free checks'
sh "$ROOT/tools/regen_vendor_patch.sh"
sh "$ROOT/tools/smoke.sh"

printf '%s\n' '' 'FULL_BUILD_OK' \
  'Start the server with COOP/COEP headers:' \
  "  python3 $ROOT/tools/serve_assets.py --directory $(dirname "$ROOT") --port 8081" \
  'Then hard-reload:' \
  '  http://127.0.0.1:8081/nina_web/spikes/uewasm/out_engine_v3/web/index.html?debug=1' \
  'Confirm in DevTools: crossOriginIsolated === true, shared ring active,' \
  'guest-consumed input increases, logo pacing is retail speed, audio works.'
