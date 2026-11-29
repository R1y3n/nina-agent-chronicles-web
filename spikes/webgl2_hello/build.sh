#!/bin/sh
# Build Spike A with the isolated Emscripten SDK.
set -eu
HERE=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
ROOT=$(CDPATH= cd -- "$HERE/../.." && pwd)
export EMSDK="$ROOT/vendor/emsdk"
# emsdk_env.sh needs bash/zsh to locate itself; set the config/PATH directly so
# this script works under plain /bin/sh too.
export EM_CONFIG="$EMSDK/.emscripten"
export PATH="$EMSDK/upstream/emscripten:$EMSDK/node/24.19.0_64bit/bin:$PATH"
emcc "$HERE/hello.c" \
    -O1 \
    -sUSE_WEBGL2=1 \
    -sMIN_WEBGL_VERSION=2 \
    -sALLOW_MEMORY_GROWTH=1 \
    -o "$HERE/index.html"
echo "SPIKE_A_BUILD_OK: $HERE/index.html"
