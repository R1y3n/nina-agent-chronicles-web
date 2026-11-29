#!/bin/sh
# Regenerate the vendored UEWASM patch from the current working tree.  The
# runtime/hle_nina.c file is untracked in the vendor clone, so append a proper
# git-style new-file diff for it.  No commit or index change is made.
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
UEW="$ROOT/vendor/UEWASM"
PATCH="$ROOT/patches/uewasm-nina-web-port.patch"

cd "$UEW"
git diff --binary -- . > "$PATCH"

if [ -f runtime/hle_nina.c ]; then
  git diff --no-index --binary /dev/null runtime/hle_nina.c |
    sed \
      -e 's|^diff --git a/dev/null b/runtime/hle_nina.c$|diff --git a/runtime/hle_nina.c b/runtime/hle_nina.c|' \
      -e 's|^--- /dev/null$|--- /dev/null|' \
      -e 's|^+++ b/runtime/hle_nina.c$|+++ b/runtime/hle_nina.c|' >> "$PATCH"
fi

# A reverse apply check proves the patch still describes exactly this tree.
git apply --check --reverse "$PATCH"
printf 'VENDOR_PATCH_OK %s lines\n' "$(wc -l < "$PATCH")"
