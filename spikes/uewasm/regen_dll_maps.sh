#!/bin/sh
# Regenerate every in-scope DLL function map with the current root discovery
# rules (direct calls, jcc targets, immediate code addresses, data pointers).
set -eu
HERE=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
ROOT=$(CDPATH= cd -- "$HERE/../.." && pwd)
UNITS="$HERE/dll_units"
cd "$ROOT"

MODULES=${*:-"ltmsg cres sres cshell object server"}

for n in $MODULES; do
  case "$n" in
    ltmsg) exe="/home/hp/proj/git/nina/Nina Agent Chronicles/ltmsg.dll" ;;
    server) exe="/home/hp/proj/git/nina/nina_linux_runtest/server.dll" ;;
    cres|sres|cshell) exe="/home/hp/proj/git/nina/NINA/$(printf '%s' "$n" | tr '[:lower:]' '[:upper:]').DLL" ;;
    object) exe="/home/hp/proj/git/nina/NINA/OBJECT.LTO" ;;
  esac
  roots="$UNITS/${n}_extra_roots.txt"
  extra=''
  if [ -f "$roots" ]; then
    extra=$(sed -e 's/#.*$//' -e '/^[[:space:]]*$/d' "$roots" | paste -sd, -)
  fi
  echo "=== roots $n ==="
  LT_EXTRA_ROOTS="$extra" python3 tools/uewasm_code_units.py \
    --exe "$exe" \
    --units "$UNITS/$n.units" \
    --out "$UNITS/${n}_functions.json" \
    --split-every "${SPLIT_EVERY:-0}"
done

echo DLL_MAPS_REGEN_OK
