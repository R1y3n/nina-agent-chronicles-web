#!/bin/sh
# Compile and run the native AIL/MSS HLE test.  No WASM build or browser is
# needed: hle_nina.c is included directly with host-boundary stubs.
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
CC=${CC:-cc}
WORK=$(mktemp -d /tmp/opencode/nina-audio-hle.XXXXXX)
trap 'rm -rf "$WORK"' EXIT

# The native test includes hle_nina.c directly; confirm that the production
# scheduler actually calls the no-async mixer entry point.
grep -q 'nr_mss_tick();' "$ROOT/vendor/UEWASM/runtime/sched.c"
# Only the bounded engine stream thread may be run on the synchronous stack;
# CSHELL's crash-reporter thread must remain exited.
grep -q 't->start == 0x44e4c0ull' "$ROOT/vendor/UEWASM/runtime/sched.c"
# PCM is int16 and must be normalized before summing; otherwise loud samples
# saturate the output clamp and sound like noise.  The no-async tick also has
# to produce frames by wall clock instead of one fixed pass per guest tick.
grep -qF '1.0f / 32768.0f' "$ROOT/vendor/UEWASM/runtime/hle_nina.c"
grep -qF 'mss_mix_pass_n(need)' "$ROOT/vendor/UEWASM/runtime/hle_nina.c"

"$CC" -std=gnu11 -DUEW_NO_ASYNC -DUEW_G32 \
  -I"$ROOT/vendor/UEWASM/runtime" \
  -ffunction-sections -fdata-sections \
  "$ROOT/tools/test_audio_hle.c" \
  -Wl,--gc-sections -lm -o "$WORK/test_audio_hle"

"$WORK/test_audio_hle"
