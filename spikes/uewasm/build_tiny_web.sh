#!/bin/sh
# Build a browser shell for Spike B's lifted tiny PE. The guest's printf goes
# through UEWASM's host_log -> Module.print -> console.log.
set -eu
HERE=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
ROOT=$(CDPATH= cd -- "$HERE/../.." && pwd)
UEW="$ROOT/vendor/UEWASM"
OUT="$HERE/out_tiny"
WEB="$OUT/web"
BIN="$UEW/rustlift/target/release"
EMSDK="$ROOT/vendor/emsdk"
NODE_BIN="$EMSDK/node/24.19.0_64bit/bin"

export UEWASM_HOME="$UEW"
export PATH="$BIN:$NODE_BIN:$EMSDK/upstream/emscripten:$PATH"

echo 'UEW_TINY_REFRESH_START'
"$BIN/uewrecomp" refresh "$OUT/gen" "$UEW/runtime" "$UEW/assets/stdcall32.json"
echo 'UEW_TINY_REFRESH_OK'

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
    "mem64": False,
    "mem64_defines": [],
    "lto": False,
    "extra_cflags": [],
    "times_file": "",
    "debug_panel": True,
    "names": False,
    "wasm_opt": False,
    "web_name": "web",
    "game_files": False,
    "backend_script": "",
    "node_fs": False,
    "embed": True,
    "compile_jobs": 4,
    "budget_mb": 4096,
}
(out / "tiny_compile_job.json").write_text(json.dumps(job, indent=2) + "\n")
PY

echo 'UEW_TINY_COMPILE_START'
"$BIN/uewbuild" compile "$OUT/tiny_compile_job.json"
echo 'UEW_TINY_WEB_BUILD_OK'

python3 - "$WEB" <<'PY'
import json, sys
from pathlib import Path
web = Path(sys.argv[1]).resolve()
job = {
    "web": str(web),
    "args": ["--image", "/image.bin", "--exe", "tiny.exe"],
    "title": "UEWASM lifted tiny PE",
    "width": 800,
    "height": 600,
    "native": False,
    "save": "/save/tiny",
    "part_mb": 24,
    "show_fps": False,
    "async_shaders": True,
    "debug_panel": True,
    "placeholders": False,
    "cache_mb": 640,
    "gpu_mb": 2048,
    "threads": "coop",
    "mem64": False,
    "seed": {},
    "steam": {"mode": "offline", "url": "http://localhost:3000", "relay": False, "versions": []},
    "wisp": {},
    "epic": {"mode": "off"},
}
(web.parent / "tiny_shell_job.json").write_text(json.dumps(job, indent=2) + "\n")
PY

echo 'UEW_TINY_SHELL_START'
"$BIN/uewbuild" shell "$OUT/tiny_shell_job.json"
echo 'UEW_TINY_SHELL_OK'
