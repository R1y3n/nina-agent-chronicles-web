#!/bin/sh
# Automated, browser-free smoke tests. Real-browser checks are documented in
# the spike README files and must be performed by the user.
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
cd "$ROOT"

printf '%s\n' '[1/14] Spike A build'
sh spikes/webgl2_hello/build.sh

printf '%s\n' '[2/14] Spike F JS REZ index'
node spikes/rez/test.mjs

printf '%s\n' '[3/14] Spike F2 WASM build'
sh spikes/rez_wasm/build.sh

printf '%s\n' '[4/14] Spike F2 WASM REZ read'
node spikes/rez_wasm/test.mjs

printf '%s\n' '[5/14] Phase 1 PCX decode from REZ'
node spikes/rez_quad/test.mjs

printf '%s\n' '[6/14] Browser REZ VFS adapter'
node tools/test_rez_files.cjs

printf '%s\n' '[7/14] Shared-memory input ring'
node tools/test_input_ring.cjs

printf '%s\n' '[8/14] Generated shell patch markers'
node tools/test_shell_patches.cjs

printf '%s\n' '[9/14] UEWASM HLE import refresh'
sh tools/test_hle_refresh.sh

printf '%s\n' '[10/14] AIL/MSS decode, playback triggers and PCM mixer'
sh tools/test_audio_hle.sh

printf '%s\n' '[11/14] IndexedDB cache-key bump'
sh tools/test_cache_key_bump.sh

printf '%s\n' '[12/14] Single gzip WASM artifact'
python3 tools/test_wasm_gz.py

printf '%s\n' '[13/14] Light PE root maps'
python3 tools/test_light_root_maps.py

printf '%s\n' '[14/15] Shared-memory PCM audio ring'
node tools/test_audio_ring.cjs

printf '%s\n' '[15/15] Shipped SceneDesc ABI offsets'
sh tools/test_scene_abi.sh

echo WEB_SMOKE_OK
