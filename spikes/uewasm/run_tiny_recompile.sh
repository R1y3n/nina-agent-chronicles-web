#!/bin/sh
# Spike B: build a tiny 32-bit x86 PE and recompile it with UEWASM's Linux CLI.
# This stops after C generation; native/browser execution is a separate step.
set -eu
HERE=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
ROOT=$(CDPATH= cd -- "$HERE/../.." && pwd)
UEWASM="$ROOT/vendor/UEWASM"
BIN="$UEWASM/rustlift/target/release"
OUT="$HERE/out_tiny"

i686-w64-mingw32-gcc -m32 -O0 -fno-omit-frame-pointer -o "$HERE/tiny.exe" "$HERE/tiny.c"
mkdir -p "$OUT"

python3 - "$HERE/tiny.exe" "$OUT" "$UEWASM" > "$HERE/job_tiny.json" <<'PY'
import json, sys
exe, out, uewasm = sys.argv[1:4]
print(json.dumps({
    "exe": exe,
    "out": out,
    "mem_mb": 64,
    "search": [],
    "extra": [],
    "system_dlls": False,
    "runtime": f"{uewasm}/runtime",
    "stdcall_cache": f"{uewasm}/assets/stdcall32.json",
}, indent=2))
PY

UEWASM_HOME="$UEWASM" "$BIN/uewrecomp" recompile "$HERE/job_tiny.json"
echo "SPIKE_B_RECOMPILE_OK: $OUT"
