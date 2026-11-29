# Nina Agent Chronicles — Web

Browser/WASM port of the 32-bit LithTech Talon engine in **Nina Agent Chronicles**. The original PE engine and game DLLs are statically recompiled with a patched UEWASM; rendering is a source-level WebGL2 HLE; Miles PCM is decoded and mixed in C and delivered to the page through a shared audio ring.

**Status: experimental, not playable yet.** This repository is source-only: no game assets, binaries, generated WASM, or vendored upstream clones are included.

## Setup

Expected local siblings of this repo:

- `../linuxport/lt_re/` — validated code units and original PE engine
- `../nina_linux_runtest/` — game DLLs and installed runtime
- `../Nina Agent Chronicles/NINA.REZ` — compact archive used as the only REZ
- `vendor/UEWASM` — pinned at `c5a9e5c5d299b0dac8376c58868e159e72ea5ce8` with `patches/uewasm-nina-web-port.patch` applied
- `vendor/emsdk` — Emscripten 7.0.1

Launch arguments are fixed to `-rez NINA.REZ`; do not extract or copy REZ payloads.

## Build and test

```sh
sh tools/smoke.sh          # browser-free checks
sh build_heavy_nina3d.sh   # full PE recompile + WASM link + shell generation
```

Serve with COOP/COEP headers and byte ranges:

```sh
python3 tools/serve_assets.py --directory .. --port 8081
```

Open `/<repo-folder>/spikes/uewasm/out_engine_v3/web/index.html?debug=1` and confirm `crossOriginIsolated === true`.

## Layout

- `app/` — worker shell, REZ VFS, input and audio rings
- `patches/` — UEWASM runtime/recompiler modifications
- `spikes/` — reproducible build and experiment scripts
- `tools/` — tests, asset indexing, root-map and shell helpers
- `build_heavy_nina3d.sh` — full rebuild driver

UEWASM is AGPL-3.0; keep its obligations when redistributing the patched toolchain. Other Markdown notes are intentionally ignored; this README is the only committed documentation.
