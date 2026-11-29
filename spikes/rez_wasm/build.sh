#!/bin/sh
# Build the REZ VFS import spike with the isolated Emscripten SDK.
set -eu
HERE=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
ROOT=$(CDPATH= cd -- "$HERE/../.." && pwd)
export EMSDK="$ROOT/vendor/emsdk"
export EM_CONFIG="$EMSDK/.emscripten"
export PATH="$EMSDK/upstream/emscripten:$EMSDK/node/24.19.0_64bit/bin:$PATH"
emcc "$HERE/rez_read.c" \
    -O1 \
    -sMODULARIZE=1 \
    -sEXPORT_ES6=1 \
    -sEXPORTED_FUNCTIONS='["_rez_read_into_static","_rez_static_ptr","_rez_static_capacity"]' \
    -sEXPORTED_RUNTIME_METHODS='["HEAPU8"]' \
    --js-library "$HERE/rez_library.js" \
    -o "$HERE/index.js"
echo "SPIKE_REZ_WASM_BUILD_OK: $HERE/index.js"
