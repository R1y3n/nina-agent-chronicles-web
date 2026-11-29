#!/bin/sh
# Compile a UEWASM recompile output directory into a Linux-native test binary.
# Usage: sh native_build.sh <recompile out dir> <output binary>
set -eu
HERE=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
ROOT=$(CDPATH= cd -- "$HERE/../.." && pwd)
OUT=$(CDPATH= cd -- "$1" && pwd)
BIN=$2
OBJ="$OUT/obj_native"
UEWASM="$ROOT/vendor/UEWASM"

rm -rf "$OBJ"
mkdir -p "$OBJ"
INC="-I$UEWASM/runtime -I$UEWASM/runtime/third_party/bearssl/inc -I$UEWASM/runtime/third_party/bearssl/src -I$OUT/gen"
for f in "$UEWASM"/runtime/*.c "$UEWASM"/runtime/third_party/bearssl/src/*/*.c "$OUT"/gen/*.c; do
    clang -O0 -w $INC -D_CRT_SECURE_NO_WARNINGS -c "$f" -o "$OBJ/$(echo "$f" | tr '/' '_').o"
done
clang "$OBJ"/*.o -lm -lpthread -o "$BIN"
echo "NATIVE_BUILD_OK: $BIN"
