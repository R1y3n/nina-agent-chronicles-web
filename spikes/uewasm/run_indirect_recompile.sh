#!/bin/sh
# Spike C follow-up: test external function roots and the startup patch table.
set -eu
HERE=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
ROOT=$(CDPATH= cd -- "$HERE/../.." && pwd)
UEWASM="$ROOT/vendor/UEWASM"
BIN="$UEWASM/rustlift/target/release"
cd "$HERE"

i686-w64-mingw32-gcc -m32 -O0 -fno-omit-frame-pointer -o indirect.exe indirect.c

# 1. baseline: data pointer calls orig()
python3 make_indirect_job.py indirect.exe out_indirect_base "$UEWASM" > job_indirect_base.json
UEWASM_HOME="$UEWASM" "$BIN/uewrecomp" recompile job_indirect_base.json
sh native_build.sh out_indirect_base spike_c_baseline
BASE_OUT=$(./spike_c_baseline --image out_indirect_base/image.bin --root . --exe indirect.exe 2>&1 || true)
printf '%s\n' "$BASE_OUT"

# 2. startup patch: data pointer now calls alt()
python3 make_indirect_job.py indirect.exe out_indirect_patch "$UEWASM" --patch > job_indirect_patch.json
UEWASM_HOME="$UEWASM" "$BIN/uewrecomp" recompile job_indirect_patch.json
sh native_build.sh out_indirect_patch spike_c_patch
PATCH_OUT=$(./spike_c_patch --image out_indirect_patch/image.bin --root . --exe indirect.exe 2>&1 || true)
printf '%s\n' "$PATCH_OUT"

# 3. no .pdata: same roots supplied externally via external_functions
python3 make_nopdata_job.py indirect.exe indirect_nopdata.exe out_indirect_base/gen/funcs.h out_indirect_nopdata "$UEWASM" > job_indirect_nopdata.json
UEWASM_HOME="$UEWASM" "$BIN/uewrecomp" recompile job_indirect_nopdata.json
sh native_build.sh out_indirect_nopdata spike_c_nopdata
NOPDATA_OUT=$(./spike_c_nopdata --image out_indirect_nopdata/image.bin --root . --exe indirect_nopdata.exe 2>&1 || true)
printf '%s\n' "$NOPDATA_OUT"

case "$BASE_OUT" in *SPIKE_C_ORIG*) echo 'SPIKE_C_BASE_OK';; *) echo 'SPIKE_C_BASE_FAIL';; esac
case "$PATCH_OUT" in *SPIKE_C_ALT*) echo 'SPIKE_C_PATCH_OK';; *) echo 'SPIKE_C_PATCH_FAIL';; esac
case "$NOPDATA_OUT" in *SPIKE_C_ORIG*) echo 'SPIKE_C_NOPDATA_OK';; *) echo 'SPIKE_C_NOPDATA_FAIL';; esac
