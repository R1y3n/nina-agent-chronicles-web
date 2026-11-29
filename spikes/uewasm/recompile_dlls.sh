#!/bin/sh
# Generate and run uewrecomp jobs for Nina DLLs using in-scope code-unit maps.
# Usage: sh spikes/uewasm/recompile_dlls.sh [module ...]
# Default: all six modules.
set -eu
HERE=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
ROOT=$(CDPATH= cd -- "$HERE/../.." && pwd)
UEW="$ROOT/vendor/UEWASM"
BIN="$UEW/rustlift/target/release"
UNITS="$HERE/dll_units"

if [ "$#" -gt 0 ]; then
  MODULES="$*"
else
  MODULES="ltmsg cres sres cshell object server"
fi

for n in $MODULES; do
  case "$n" in
    ltmsg) exe="/home/hp/proj/git/nina/Nina Agent Chronicles/ltmsg.dll" ;;
    server) exe="/home/hp/proj/git/nina/nina_linux_runtest/server.dll" ;;
    cres|sres|cshell) exe="/home/hp/proj/git/nina/NINA/$(printf '%s' "$n" | tr '[:lower:]' '[:upper:]').DLL" ;;
    object) exe="/home/hp/proj/git/nina/NINA/OBJECT.LTO" ;;
    *) echo "unknown module: $n" >&2; exit 2 ;;
  esac

  job="$UNITS/job_${n}.json"
  echo "=== job $n ==="
  python3 "$ROOT/tools/make_uewdll_job.py" \
    --functions "$UNITS/${n}_functions.json" \
    --exe "$exe" \
    --out "$UNITS/out_$n" \
    --uewasm "$UEW" \
    --external-only \
    --search "/home/hp/proj/git/nina/NINA" \
    --search "/home/hp/proj/git/nina/Nina Agent Chronicles" \
    --search "/home/hp/proj/git/nina/nina_linux_runtest" \
    > "$job"

  echo "=== recompile $n ==="
  UEWASM_HOME="$UEW" "$BIN/uewrecomp" recompile "$job"
done

echo DLL_RECOMPILE_OK
