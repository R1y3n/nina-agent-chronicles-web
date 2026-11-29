#!/bin/sh
# Verify bump_cache_key.py handles both cache-key spellings without editing the
# working source.
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
WORK=$(mktemp -d /tmp/opencode/nina-cache-key.XXXXXX)
trap 'rm -rf "$WORK"' EXIT

for style in quoted concatenated; do
  if [ "$style" = quoted ]; then
    printf '%s\n' 'const CACHE_KEY = "nina-engine-v3-17";' > "$WORK/$style.js"
  else
    printf '%s\n' 'const CACHE_KEY = "nina-engine-v3-" + 17; // bump' > "$WORK/$style.js"
  fi
  python3 "$ROOT/tools/bump_cache_key.py" "$WORK/$style.js"
  python3 - "$style" "$WORK/$style.js" <<'PY'
import re, sys
from pathlib import Path
style, path = sys.argv[1], Path(sys.argv[2])
expected = {
    "quoted": 'const CACHE_KEY = "nina-engine-v3-18";',
    "concatenated": 'const CACHE_KEY = "nina-engine-v3-" + 18; // bump',
}[style]
if path.read_text().strip() != expected:
    raise SystemExit(f"{style}: got {path.read_text().strip()!r}, expected {expected!r}")
PY
done

echo CACHE_KEY_BUMP_OK
