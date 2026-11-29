#!/bin/sh
# Iteratively record runtime trap addresses as lift roots until the lifted
# engine boots past them. Each iteration rebuilds the full browser shell.
# Usage: sh tools/uewasm_boot_root_loop.sh [max_iterations]
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
cd "$ROOT"
MAX=${1:-12}
D=/tmp/opencode/nina-node-engine-boot

i=0
while [ "$i" -lt "$MAX" ]; do
  i=$((i + 1))
  echo "=== boot iteration $i/$MAX ==="
  sh spikes/uewasm/rebuild_engine_branchroots.sh > /tmp/opencode/nina-boot-iteration.log 2>&1 || true
  TRAP=$(grep -o -m1 '\[trap\] call to [0-9a-fA-F]*' /tmp/opencode/nina-boot-iteration.log | awk '{print $4}' || true)
  COMPILE_ERROR=$(grep -o -m1 'CompileError: [^)]*' /tmp/opencode/nina-boot-iteration.log || true)
  if [ -n "$COMPILE_ERROR" ]; then
    echo "WASM_COMPILE_ERROR: $COMPILE_ERROR" >&2
    tail -40 /tmp/opencode/nina-boot-iteration.log >&2
    exit 2
  fi
  if [ -z "$TRAP" ]; then
    echo "NO_TRAP_AFTER_$((i - 1))_NEW_ROOTS"
    tail -40 /tmp/opencode/nina-boot-iteration.log
    exit 0
  fi
  echo "trap address: $TRAP"
  INFO=$(python3 tools/uewasm_add_boot_root.py "$TRAP")
  echo "$INFO"
  case "$INFO" in
    *lithtechreal.exe*) ;;
    *dll_units/*_extra_roots.txt*)
      stem=$(printf '%s' "$INFO" | sed -n 's#.*/dll_units/\([^/]*\)_extra_roots.txt.*#\1#p')
      sh spikes/uewasm/regen_dll_maps.sh "$stem"
      ;;
    *) echo "unexpected root target: $INFO" >&2; exit 2 ;;
  esac
done

echo "BOOT_ROOT_LOOP_LIMIT_REACHED"
