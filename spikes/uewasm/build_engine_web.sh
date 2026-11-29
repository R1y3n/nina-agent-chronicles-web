#!/bin/sh
# Compile the already-lifted Nina engine C into web/game.wasm + game.js.
# Uses UEWASM's low-level chain because uewasm-cli recomp would re-run lifting
# and drop Nina's external_functions/startup_patches inputs.
set -eu
HERE=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
ROOT=$(CDPATH= cd -- "$HERE/../.." && pwd)
UEW="$ROOT/vendor/UEWASM"
OUT="${OUT_DIR:-$HERE/out_engine}"
BIN="$UEW/rustlift/target/release"
EMSDK="$ROOT/vendor/emsdk"
NODE_BIN="$EMSDK/node/24.19.0_64bit/bin"

export UEWASM_HOME="$UEW"
export PATH="$BIN:$NODE_BIN:$EMSDK/upstream/emscripten:$PATH"

echo 'UEW_ENGINE_REFRESH_START'
"$BIN/uewrecomp" refresh "$OUT/gen" "$UEW/runtime" "$UEW/assets/stdcall32.json"
echo 'UEW_ENGINE_REFRESH_OK'

python3 - "$OUT" "$UEW" "$EMSDK" "$NODE_BIN" <<'PY'
import json, os, sys
from pathlib import Path
out, uew, emsdk, node_bin = map(Path, sys.argv[1:5])
job = {
    "out": str(out.resolve()),
    "runtime": str((uew / "runtime").resolve()),
    "emcc": str((emsdk / "upstream" / "emscripten" / "emcc").resolve()),
    "env": {
        "EMSDK": str(emsdk.resolve()),
        "EM_CONFIG": str((emsdk / ".emscripten").resolve()),
        "PATH": os.pathsep.join([
            str(node_bin.resolve()),
            str((emsdk / "upstream" / "emscripten").resolve()),
            os.environ.get("PATH", ""),
        ]),
    },
    "opt": "-O0",
    "simd": True,
    "renderer": "webgl2",
    "threads": "coop",
    # No JSPI (unsupported in the user's browser) and no whole-program Asyncify:
    # both make the full lifted engine extremely link-heavy. The runtime is built in
    # synchronous mode instead, with byte ranges served by preRun XMLHttpRequest.
    "async_mode": "none",
    "mem64": False,
    "mem64_defines": [],
    "lto": False,
    "extra_cflags": [],
    "runtime_cflags": ["-DUEW_NO_ASYNC"],
    "times_file": "",
    "debug_panel": True,
    "names": os.environ.get("UEW_NAMES") == "1",
    "wasm_opt": False,
    "web_name": "web",
    "game_files": False,
    "backend_script": "",
    "node_fs": False,
    "embed": True,
    "compile_jobs": 2,
    "budget_mb": 2048,
}
(out / "compile_job.json").write_text(json.dumps(job, indent=2) + "\n")
PY

echo 'UEW_ENGINE_COMPILE_START'
"$BIN/uewbuild" compile "$OUT/compile_job.json"
echo 'UEW_ENGINE_WEB_BUILD_OK'
