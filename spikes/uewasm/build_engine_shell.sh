#!/bin/sh
# Lightweight Nina web shell builder.
#
# The full uewbuild compile/link pass is intentionally NOT used here: it took
# >5 minutes and hammered the disk.  The compiled WASM parts in out_engine_v3
# are already synchronous and intact, so this script only restores/adapts the
# generated JavaScript glue and rewrites index.html into a worker host.
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
OUT=${OUT_DIR:-$ROOT/spikes/uewasm/out_engine_v3}
WEB=$OUT/web
GLUE_SRC=${GLUE_SRC:-$ROOT/spikes/uewasm/out_engine/web/game.js}
PAGE_SRC=${PAGE_SRC:-$ROOT/spikes/uewasm/out_engine/web/index.html}

# Always start from the pristine generated files.  That makes this builder
# idempotent: rerunning it cannot double-apply the shims or the worker shell.
# A full rebuild sends the freshly generated files from this same directory;
# cp refuses to copy a file onto itself, so use Python for that case.
if [ -f "$GLUE_SRC" ] && [ "$(readlink -f "$GLUE_SRC")" != "$(readlink -f "$WEB/game.js")" ]; then
  cp "$GLUE_SRC" "$WEB/game.js"
else
  python3 -c 'import shutil,sys; shutil.copyfile(sys.argv[1],sys.argv[2])' "$GLUE_SRC" "$WEB/game.js"
fi

python3 - "$WEB/game.js" "$PAGE_SRC" "$WEB/index.html" "$WEB" "$ROOT/app/audio_ring.js" <<'PY'
import json, re, sys, time
from pathlib import Path

glue_path, template_path, page_path, web_dir, audio_src_path = map(Path, sys.argv[1:6])
stamp = str(int(time.time()))

# ---------------------------------------------------------------- glue ----
g = glue_path.read_text()

# This glue came from a JSPI/Asyncify build.  The WASM parts we are reusing are
# synchronous, so both instrumentation hooks must be identity operations.
g = g.replace(
    "  Asyncify.instrumentWasmImports(wasmImports);",
    "  // Synchronous Nina build: Asyncify import instrumentation disabled.")
g = g.replace(
    "    wasmExports = Asyncify.instrumentWasmExports(wasmExports);",
    "    // Synchronous Nina build: Asyncify export instrumentation disabled.")

# OffscreenCanvas has no .style, and the Safari workaround assumes an
# HTMLCanvasElement.
g = g.replace(
    'if (c) c.style.cursor = show ? "default" : "none";',
    'if (c && c.style) c.style.cursor = show ? "default" : "none";')
safari = '''    if (!canvas.getContextSafariWebGL2Fixed) {
      canvas.getContextSafariWebGL2Fixed = canvas.getContext;
      /** @type {function(this:HTMLCanvasElement, string, (Object|null)=): (RenderingContext|null)} */ function fixedGetContext(ver, attrs) {
        var gl = canvas.getContextSafariWebGL2Fixed(ver, attrs);
        return ((ver == "webgl") == (gl instanceof WebGLRenderingContext)) ? gl : null;
      }
      canvas.getContext = fixedGetContext;
    }
'''
assert safari in g, 'unexpected glue: Safari WebGL workaround changed'
g = g.replace(safari, '')

# The compiled C canvas probes ask for document.getElementById("canvas").  The
# synchronous runtime now lives in a worker, where `document` does not exist,
# so both gpu_web_backend() and the Nina renderer were taking their headless
# path and skipping every 3D draw.  Module.canvas is the worker's WebGL2
# OffscreenCanvas; point the probes at it.
canvas_probe = '(typeof document !== "undefined" && document.getElementById("canvas")) ? 1 : 0'
canvas_probe_new = ('((typeof Module !== "undefined" && Module.canvas) || '
                    '(typeof document !== "undefined" && document.getElementById("canvas"))) ? 1 : 0')
g = g.replace(canvas_probe, canvas_probe_new)

# Count events as the guest consumes them.  The worker cannot run a timer while
# WASM is executing, so the counters travel with each completed frame.
old_next = '''function _web_next_event(out) {
  out >>>= 0;
  const q = Module.uewInput;
  if (!q || !q.length) return 0;
  const e = q.shift();
  for (let i = 0; i < 5; i++) HEAP32[out / 4 + i >>> 0] = e[i];
  return 1;
}'''
assert old_next in g, 'unexpected glue: web_next_event changed'
new_next = '''function _web_next_event(out) {
  out >>>= 0;
  // The runtime never returns to the worker event loop, so postMessage events
  // cannot arrive while WASM runs.  The page writes this ring directly instead.
  const ev = globalThis.NinaInputRing && Module.uewInputRing
    ? globalThis.NinaInputRing.pop(Module.uewInputRing) : null;
  if (ev) {
    for (let i = 0; i < 5; i++) HEAP32[out / 4 + i >>> 0] = ev[i];
    if (Module.uewInputStats) Module.uewInputStats.consumed++;
    Module.uewLastEvent = ev;
    return 1;
  }
  const q = Module.uewInput;
  if (!q || !q.length) return 0;
  const e = q.shift();
  for (let i = 0; i < 5; i++) HEAP32[out / 4 + i >>> 0] = e[i];
  if (Module.uewInputStats) Module.uewInputStats.consumed++;
  Module.uewLastEvent = e;
  return 1;
}'''
g = g.replace(old_next, new_next)

# Audio resume listeners used to be attached to window.  A worker has no
# window; use globalThis so an audio open cannot throw before audio is wired.
g = g.replace(
    'for (const ev of [ "keydown", "mousedown", "touchstart", "pointerdown" ]) window.addEventListener(ev, resume, {',
    'for (const ev of [ "keydown", "mousedown", "touchstart", "pointerdown" ]) globalThis.addEventListener?.(ev, resume, {')

# The worker never returns to its event loop while WASM runs, so an in-worker
# AudioWorklet can never finish addModule() or receive port messages.  Replace
# the generated WebAudio push path with a synchronous producer into the SAB
# ring that the page drains.  Recent glue generated from uew_host.js is already
# ring-aware; in that case this block is a no-op.
a_start = g.find("function _js_audio_open(rate) {")
a_end = g.find("function _net_avail(id) {", a_start) if a_start >= 0 else -1
if a_start >= 0 and a_end > a_start and "NinaAudioRing" not in g[a_start:a_end]:
    new_audio = r'''function _js_audio_open(rate) {
  if (Module.uewAudio) return 1;
  const R = globalThis.NinaAudioRing;
  const ring = Module.uewAudioRing || (R && Module.uewAudioSab
    ? (Module.uewAudioRing = R.attach(Module.uewAudioSab)) : null);
  if (ring) {
    Module.uewAudio = { ring, rate, peak: 0, pushed: 0, start: -1 };
    if (typeof console !== "undefined" && console.log)
      console.log("[audio] shared PCM ring attached (" + ring.cap + " frames)");
    return 1;
  }
  if (typeof AudioContext === "undefined" || !globalThis.AudioWorkletNode) return 0;
  const A = Module.uewAudio = {
    ctx: new AudioContext({ sampleRate: rate, latencyHint: "interactive" }),
    node: null, pushed: 0, start: -1, rate, pending: []
  };
  const code = `class P extends AudioWorkletProcessor {
        constructor() { super(); this.q = []; this.off = 0; this.port.onmessage = (e) => this.q.push(e.data); }
        process(inp, out) {
            const L = out[0][0], R = out[0][1] || out[0][0];
            for (let i = 0; i < L.length; i++) {
                while (this.q.length && this.off >= this.q[0].length) { this.q.shift(); this.off = 0; }
                if (!this.q.length) { L[i] = 0; R[i] = 0; continue; }
                const b = this.q[0]; L[i] = b[this.off]; R[i] = b[this.off + 1]; this.off += 2;
            }
            return true;
        } }
        registerProcessor("uew-out", P);`;
  const url = URL.createObjectURL(new Blob([ code ], { type: "text/javascript" }));
  A.ctx.audioWorklet.addModule(url).then(() => {
    A.node = new AudioWorkletNode(A.ctx, "uew-out", { outputChannelCount: [ 2 ] });
    A.node.connect(A.ctx.destination);
    for (const b of A.pending) A.node.port.postMessage(b, [ b.buffer ]);
    A.pending = [];
  });
  const resume = () => {
    if (A.ctx.state !== "running") A.ctx.resume();
  };
  for (const ev of [ "keydown", "mousedown", "touchstart", "pointerdown" ]) globalThis.addEventListener?.(ev, resume, {
    capture: true
  });
  return 1;
}

function _js_audio_queued() {
  const A = Module.uewAudio;
  if (!A) return 0;
  if (A.ring) return globalThis.NinaAudioRing.queued(A.ring);
  // Page-thread fallback: time still passes while audio is locked.
  const live = A.ctx.state === "running" && !!A.node;
  const now = live ? A.ctx.currentTime : performance.now() / 1e3;
  if (A.live !== live || A.start < 0) {
    A.live = live;
    A.start = now;
    A.pushed = 0;
  }
  const played = (now - A.start) * A.rate;
  if (A.pushed < played) {
    A.start = now;
    A.pushed = 0;
    return 0;
  }
  return Math.round(A.pushed - played);
}

function _js_audio_restart() {
  const A = Module.uewAudio;
  if (!A) return;
  if (A.ring) {
    globalThis.NinaAudioRing.reset(A.ring);
    A.start = -1;
    return;
  }
  A.start = -1;
}

function _js_audio_write(frames, count) {
  frames >>>= 0;
  const A = Module.uewAudio;
  if (!A) return;
  const src = HEAPF32.subarray(frames / 4 >>> 0, frames / 4 + count * 2 >>> 0);
  for (let i = 0; i < src.length; i += 8) {
    const v = Math.abs(src[i]);
    if (v > (A.peak || 0)) A.peak = v;
  }
  if (A.ring) {
    globalThis.NinaAudioRing.write(A.ring, src, count);
    A.pushed += count;
    return;
  }
  if (!A.live) {
    A.pushed += count;
    return;
  }
  const b = new Float32Array(count * 2);
  b.set(src);
  A.pushed += count;
  if (A.node) A.node.port.postMessage(b, [ b.buffer ]);
  else if (A.pending.length < 64) A.pending.push(b);
}

'''
    g = g[:a_start] + new_audio + g[a_end:]

# The synchronous present() in the WASM blits the finished frame to the
# default framebuffer.  Capture that blit into an ImageBitmap and hand it to
# the page; the worker's own event loop cannot be relied on to composite.
old_blit = ('var _emscripten_glBlitFramebuffer = (x0, x1, x2, x3, x4, x5, x6, x7, x8, x9) => '
            'GLctx.blitFramebuffer(x0, x1, x2, x3, x4, x5, x6, x7, x8, x9);')
assert old_blit in g, 'unexpected glue: glBlitFramebuffer wrapper changed'
new_blit = r'''var ninaLastFrame = 0, ninaPresentCount = 0;
var _emscripten_glBlitFramebuffer = (x0, x1, x2, x3, x4, x5, x6, x7, x8, x9) => {
  GLctx.blitFramebuffer(x0, x1, x2, x3, x4, x5, x6, x7, x8, x9);
  const dx = x4 | 0, dy = x5 | 0, w = (x6 - x4) | 0, h = (x7 - x5) | 0;
  // Tiny early blits are splash/loading artefacts; posting them makes the page
  // resize to a 30x30 square and the first frame appears to be missing.
  if (!Module.uewPresent || w < 320 || h < 200) return;
  const now = performance.now();
  // Sleep at present time, not just skip the copy: otherwise the game loop
  // races through the two intro logos at many times retail pace.
  if (ninaLastFrame && now - ninaLastFrame < 33) ninaWait(33 - (now - ninaLastFrame));
  ninaLastFrame = performance.now();

  const row = w * 4, px = new Uint8Array(row * h);
  GLctx.readPixels(dx, dy, w, h, GLctx.RGBA, GLctx.UNSIGNED_BYTE, px);
  // WebGL rows are bottom-up; ImageData rows are top-down.
  const tmp = new Uint8Array(row);
  for (let y = 0; y < (h >> 1); y++) {
    tmp.set(px.subarray(y * row, (y + 1) * row));
    px.copyWithin(y * row, (h - 1 - y) * row, (h - y) * row);
    px.set(tmp, (h - 1 - y) * row);
  }

  const c = Module.uewPresentCanvas || (Module.uewPresentCanvas = new OffscreenCanvas(w, h));
  if (c.width !== w || c.height !== h) { c.width = w; c.height = h; }
  const ctx = c.getContext("2d");
  if (!ctx) return;
  ctx.putImageData(new ImageData(new Uint8ClampedArray(px.buffer), w, h), 0, 0);
  const bitmap = c.transferToImageBitmap();
  if (bitmap) Module.uewPresent(bitmap, w, h, Module.uewInputStats);
  if (++ninaPresentCount === 1 || ninaPresentCount % 600 === 0)
    console.log("[ren] present #" + ninaPresentCount + " (" + w + "x" + h + " bitmap at " + dx + "," + dy + ")");
};'''
g = g.replace(old_blit, new_blit)

# Bridge imports that exist in the newer WASM but not in the older glue.
anchor = '// Imports from the Wasm binary.\n'
assert anchor in g, 'unexpected glue: wasm import section changed'
shims = r'''// --- Nina synchronous-build compatibility shims --------------------------
var ASM_CONSTS = {
  0: () => 1,  // hle_nina.c canvas probe
  1: () => 1,  // gpu_null.c DOM probe
};
function _emscripten_asm_const_int(code, sigPtr, argBuf) {
  if (!(code in ASM_CONSTS)) console.warn("[asm] unknown EM_ASM code " + code);
  return 1;
}
var _glClearColor = (r, g, b, a) => GLctx.clearColor(r, g, b, a);
var _glClear = mask => GLctx.clear(mask);
var _glDeleteTextures = (n, ids) => {
  for (let i = 0; i < n; i++) GLctx.deleteTexture(GL.textures[ids + i] || null);
};
var _glCheckFramebufferStatus = target => GLctx.checkFramebufferStatus(target);
var _glDeleteBuffers = (n, ids) => {
  for (let i = 0; i < n; i++) GLctx.deleteBuffer(GL.buffers[ids + i] || null);
};
var _glDeleteVertexArrays = (n, ids) => {
  for (let i = 0; i < n; i++) GLctx.deleteVertexArray(GL.vaos[ids + i] || null);
};
var _glReadBuffer = src => GLctx.readBuffer(src);
var _glReadPixels = (x, y, w, h, fmt, type, dst) =>
  GLctx.readPixels(x, y, w, h, fmt, type, HEAPU8, dst >>> 0);
var _glUniform4f = (loc, x, y, z, w) => GLctx.uniform4f(webglGetUniformLocation(loc), x, y, z, w);
var _glUniform1f = (loc, x) => GLctx.uniform1f(webglGetUniformLocation(loc), x);
var _glUniform3f = (loc, x, y, z) => GLctx.uniform3f(webglGetUniformLocation(loc), x, y, z);
var _glBlendFunc = (sfactor, dfactor) => GLctx.blendFunc(sfactor, dfactor);
var ninaIdleSab = null;
function ninaWait(ms) {
  ms = Math.ceil(Number(ms) || 0);
  if (ms <= 0) return;
  // With COOP/COEP Atomics.wait parks the worker without burning a core.
  if (typeof SharedArrayBuffer !== "undefined" && typeof Atomics !== "undefined" && Atomics.wait) {
    try {
      if (!ninaIdleSab) ninaIdleSab = new Int32Array(new SharedArrayBuffer(4));
      Atomics.wait(ninaIdleSab, 0, 0, ms);
      return;
    } catch (e) { /* not cross-origin isolated */ }
  }
  // The current servers have no COOP/COEP headers, so Sleep() must really
  // consume wall-clock time or splash screens play at many times retail speed.
  const end = performance.now() + ms;
  while (performance.now() < end) { /* worker-only busy wait; page stays responsive */ }
}
function uew_js_sleep(ms) { ninaWait(ms); }
function uew_js_yield() { ninaWait(0); }
function uew_js_idle(ms, wake) { ninaWait(ms); }
function uew_rf_read(id, off, len, dst) {
  return Module.uewFiles && Module.uewFiles.readSync
    ? Module.uewFiles.readSync(id, off, len, dst) : -1;
}
'''
g = g.replace(anchor, shims + anchor, 1)

# Register the shims in wasmImports.  The object literal ends just before the
# applySignatureConversions() comment in this glue version.
close = '\n};\n\n// Argument name here must shadow'
assert close in g, 'unexpected glue: wasmImports terminator changed'
extra = ''',
  /** @export */ emscripten_asm_const_int: _emscripten_asm_const_int,
  /** @export */ glClearColor: _glClearColor,
  /** @export */ glClear: _glClear,
  /** @export */ glDeleteTextures: _glDeleteTextures,
  /** @export */ glCheckFramebufferStatus: _glCheckFramebufferStatus,
  /** @export */ glDeleteBuffers: _glDeleteBuffers,
  /** @export */ glDeleteVertexArrays: _glDeleteVertexArrays,
  /** @export */ glReadBuffer: _glReadBuffer,
  /** @export */ glReadPixels: _glReadPixels,
  /** @export */ glUniform4f: _glUniform4f,
  /** @export */ glUniform1f: _glUniform1f,
  /** @export */ glUniform3f: _glUniform3f,
  /** @export */ glBlendFunc: _glBlendFunc,
  /** @export */ uew_js_sleep,
  /** @export */ uew_js_yield,
  /** @export */ uew_js_idle,
  /** @export */ uew_rf_read,'''
g = g.replace(close, extra + close, 1)
glue_path.write_text(g)

# ---------------------------------------------------------------- page ----
s = template_path.read_text()

# The template is the original two-part page-thread shell.  Point it at every
# synchronously compiled part in this output directory and stamp them so the
# worker never reuses an older cached module.
parts = sorted(
    (p.name for p in web_dir.glob("game.wasm.[0-9]*") if re.fullmatch(r"game\.wasm\.\d+", p.name)),
    key=lambda n: int(n.rsplit(".", 1)[1]),
)
assert parts, 'no compiled WASM parts found in ' + str(web_dir)
s = re.sub(r'const parts = \[[^\]]*\];',
           'const parts = [' + ', '.join('"' + p + '?v=' + stamp + '"' for p in parts) + '];',
           s, count=1)

# The lightweight loader prefers one gzip-encoded WASM response.  The build
# step creates game.wasm.gz after uewbuild shell; older outputs simply omit it.
wasm_expr = ('new URL("game.wasm.gz?v=" + stamp, location.href).href'
             if (web_dir / "game.wasm.gz").is_file() else 'null')

# Keep the legacy page-side VFS hint on the same server as the shell too.
s = re.sub(
    r'window\.uewRezUrl = new URLSearchParams\(location\.search\)\.get\("rez"\) \|\|\s*"http://127\.0\.0\.1:8082/Nina%20Agent%20Chronicles/NINA\.REZ";',
    'window.uewRezUrl = new URLSearchParams(location.search).get("rez") ||\n    new URL("../../../../../Nina%20Agent%20Chronicles/NINA.REZ", location.href).toString();',
    s, count=1)

# The worker imports these itself; the page no longer needs them.
s = re.sub(r'<script src="[^"]*runtime_defaults\.js[^"]*"></script>\s*', '', s)
s = re.sub(r'<script src="[^"]*rez_files\.js[^"]*"></script>\s*', '', s)

# Replace the page-thread game.js tag with the worker host.
script = re.search(r'<script src="game\.js[^"]*"></script>', s)
assert script, 'unexpected shell: game.js script tag not found'
inject = r'''<script src="../../../../app/audio_ring.js?v=__STAMP__"></script>
<script src="../../../../app/input_ring.js?v=__STAMP__"></script>
<script>
  // The synchronous WASM runtime never yields, so it runs in a worker.  The
  // worker owns a WebGL2 OffscreenCanvas and posts completed frames here as
  // ImageBitmaps; this page stays responsive and paints them on a 2D canvas.
  const ninaWorkerDiag = () => document.getElementById("nina-diag");
  const ninaWorkerStage = t => {
    const line = "[nina-stage] " + t;
    console.log(line);
    const d = ninaWorkerDiag();
    if (d) { d.textContent += line + "\n"; d.scrollTop = d.scrollHeight; }
  };
  window.addEventListener("error", e => ninaWorkerStage("window error: " + (e.message || e.error)));
  window.addEventListener("unhandledrejection", e => ninaWorkerStage("unhandled rejection: " + ((e.reason && e.reason.stack) || e.reason)));

  // The pristine template already installs a diagnostic div in ?debug=1.
  // Reuse it instead of creating a second element with the same id.
  if (new URLSearchParams(location.search).get("debug") === "1" && !document.getElementById("nina-diag")) {
    const d = document.createElement("div");
    d.id = "nina-diag";
    d.style.cssText = "position:fixed;right:8px;top:8px;max-width:46vw;max-height:38vh;overflow:auto;" +
      "background:#000a;color:#b6f7c2;font:12px/1.35 ui-monospace,Consolas,monospace;" +
      "padding:8px;white-space:pre-wrap;pointer-events:none;z-index:10";
    d.textContent = "NINA WebGL2 diagnostics\n";
    document.body.appendChild(d);
  }

  // Default to the same server that hosts this page.  tools/serve_assets.py
  // now supplies both COOP/COEP (for the input ring) and byte ranges, so the
  // old second port is only needed by an explicit ?rez= override.
  const ninaWorkerRezRoot = new URL("../../../../../", location.href);
  const ninaWorkerRezParam = new URLSearchParams(location.search).get("rez");
  const rezUrl = !ninaWorkerRezParam
    ? new URL("Nina%20Agent%20Chronicles/NINA.REZ", ninaWorkerRezRoot).toString() :
    /^[a-z][a-z0-9+.-]*:/i.test(ninaWorkerRezParam) ? ninaWorkerRezParam :
    new URL(ninaWorkerRezParam, ninaWorkerRezRoot).toString();

  const canvas = document.getElementById("canvas");
  // Keep the worker's render size fixed, but make the visible canvas fill the
  // viewport and letterbox the frame.  The old element-size CSS could collapse
  // the picture into a small strip at the bottom of the window.
  const renderW = canvas.width, renderH = canvas.height;
  const displayDpr = () => Math.min(window.devicePixelRatio || 1, 2);
  canvas.width = Math.max(1, Math.round(innerWidth * displayDpr()));
  canvas.height = Math.max(1, Math.round(innerHeight * displayDpr()));
  canvas.style.cssText = "position:fixed;left:0;top:0;width:100vw;height:100vh;" +
    "max-width:none;max-height:none;aspect-ratio:auto;outline:none;background:#000";
  let ctx = canvas.getContext("2d");
  let frameW = renderW, frameH = renderH;
  let viewW = canvas.width, viewH = canvas.height, frameScale = 1, offX = 0, offY = 0;
  let ninaSentEvents = 0, ninaLastStats = null;
  const relayout = () => {
    viewW = canvas.width; viewH = canvas.height;
    frameScale = Math.min(viewW / frameW, viewH / frameH);
    offX = Math.round((viewW - frameW * frameScale) / 2);
    offY = Math.round((viewH - frameH * frameScale) / 2);
  };
  relayout();
  addEventListener("resize", () => {
    canvas.width = Math.max(1, Math.round(innerWidth * displayDpr()));
    canvas.height = Math.max(1, Math.round(innerHeight * displayDpr()));
    ctx = canvas.getContext("2d");
    relayout();
  });
  const stamp = "__STAMP__";
  const wasmUrl = __WASM_URL__;
  const base = new URL("../../../../app/", location.href).href;
  // postMessage cannot be delivered while the synchronous WASM loop runs.
  // A SharedArrayBuffer ring is the only input path that reaches the guest.
  const inputRing = globalThis.NinaInputRing ? globalThis.NinaInputRing.create() : null;
  if (inputRing) ninaWorkerStage("input: shared ring active (" + inputRing.cap + " slots)");
  else ninaWorkerStage("input: shared ring unavailable; restart server with tools/serve_assets.py (COOP/COEP)");

  // Audio runs the other way: the guest writes PCM synchronously, the page
  // owns the AudioContext and drains the ring from an AudioWorklet.
  const audioRing = globalThis.NinaAudioRing ? globalThis.NinaAudioRing.create() : null;
  if (audioRing) ninaWorkerStage("audio: shared ring active (" + audioRing.cap + " frames)");
  else ninaWorkerStage("audio: shared ring unavailable; sound will be silent");
  const workerUrl = base + "nina_worker.js?v=" + stamp +
    (location.search ? "&" + location.search.slice(1) : "");
  const worker = new Worker(workerUrl);

  const mirror = text => {
    const line = String(text);
    if (/\[rez\]|\[gl\]|\[ren\]|Game initialized|LithTech build|trap|Error|Failed to load|HTTP/i.test(line)) {
      const d = ninaWorkerDiag();
      if (d) { d.textContent += line + "\n"; d.scrollTop = d.scrollHeight; }
    }
  };
  worker.onmessage = e => {
    const m = e.data || {};
    if (m.type === "present") {
      ninaLastStats = m.stats || null;
      if (m.bitmap) {
        if (m.w && m.h && (frameW !== m.w || frameH !== m.h)) {
          frameW = m.w; frameH = m.h; relayout();
        }
        ctx.fillStyle = "#000";
        ctx.fillRect(0, 0, viewW, viewH);
        ctx.drawImage(m.bitmap, offX, offY,
          Math.round(frameW * frameScale), Math.round(frameH * frameScale));
        m.bitmap.close();
        Module.uewPresents = (Module.uewPresents || 0) + 1;
      }
      return;
    }
    if (m.type === "status") { status.textContent = m.text; ninaWorkerStage("status: " + m.text); return; }
    if (m.type === "stage") { ninaWorkerStage(m.text); return; }
    if (m.type === "ready") { status.textContent = ""; ninaWorkerStage("runtime initialized"); return; }
    if (m.type === "error") { ninaWorkerStage("worker error: " + m.text); status.textContent = "Failed to load: " + m.text; return; }
    if (m.type === "log") { console.log(m.text); mirror(m.text); }
  };
  worker.onerror = e => ninaWorkerStage("worker.onerror: " + (e.message || e.error));

  worker.postMessage({
    type: "init",
    width: renderW, height: renderH,
    args: Module.arguments.slice(),
    rezUrl,
    inputSab: inputRing ? inputRing.sab : null,
    audioSab: audioRing ? audioRing.sab : null,
    wasmUrl,
    parts: parts.map(u => new URL(u, location.href).href),
    gameJs: new URL("game.js?v=" + stamp, location.href).href,
    inputRingUrl: base + "input_ring.js?v=" + stamp,
    audioRingUrl: base + "audio_ring.js?v=" + stamp,
    defaultsUrl: base + "runtime_defaults.js?v=" + stamp,
    rezUrlScript: base + "rez_files.js?v=" + stamp,
    cacheMB: Module.uewCacheMB || 640,
  });

  // The page (not the blocked worker) creates the real AudioContext.  The
  // worklet reads the shared PCM ring; the first key/click unlocks playback.
  const audioRate = 44100;
  // AudioWorkletGlobalScope has no importScripts().  Inline the ring helper so
  // the worklet module can register itself without a runtime fetch.
  const audioRingSource = __AUDIO_RING_SOURCE_JSON__;
  const audioWorkletCode = audioRingSource + `
    class NinaAudioOut extends AudioWorkletProcessor {
      constructor(options) {
        super();
        this.ring = globalThis.NinaAudioRing.attach(options.processorOptions.sab);
        this.buf = new Float32Array(256);
      }
      process(inputs, outputs) {
        const L = outputs[0][0], R = outputs[0][1] || outputs[0][0];
        const n = this.ring ? globalThis.NinaAudioRing.read(this.ring, this.buf, L.length) : 0;
        for (let i = 0; i < L.length; i++) {
          L[i] = this.buf[i * 2];
          R[i] = this.buf[i * 2 + 1];
        }
        return true;
      }
    }
    registerProcessor("nina-audio-out", NinaAudioOut);
  `;
  let ninaAudio = null, ninaAudioUnlocked = false;
  const ninaAudioStart = () => {
    if (!audioRing || ninaAudio) return;
    const AC = globalThis.AudioContext || globalThis.webkitAudioContext;
    if (!AC || !globalThis.AudioWorkletNode) {
      ninaWorkerStage("audio: Web Audio unavailable");
      return;
    }
    let ctx;
    try { ctx = new AC({ sampleRate: audioRate, latencyHint: "interactive" }); }
    catch (e) { ninaWorkerStage("audio: AudioContext failed " + ((e && e.message) || e)); return; }
    ninaAudio = { ctx, node: null };
    const url = URL.createObjectURL(new Blob([ audioWorkletCode ], { type: "text/javascript" }));
    ctx.audioWorklet.addModule(url).then(() => {
      const node = new AudioWorkletNode(ctx, "nina-audio-out", {
        outputChannelCount: [ 2 ], processorOptions: { sab: audioRing.sab }
      });
      node.connect(ctx.destination);
      ninaAudio.node = node;
      URL.revokeObjectURL(url);
      ninaWorkerStage("audio: worklet ready, context " + ctx.state);
    }).catch(e => {
      URL.revokeObjectURL(url);
      ninaWorkerStage("audio: worklet failed " + ((e && e.message) || e));
    });
  };
  const ninaAudioUnlock = () => {
    ninaAudioStart();
    const ctx = ninaAudio && ninaAudio.ctx;
    if (!ctx || ctx.state === "running") return;
    ctx.resume().then(() => {
      if (!ninaAudioUnlocked) {
        ninaAudioUnlocked = true;
        ninaWorkerStage("audio: context running");
      }
    }).catch(() => {});
  };
  for (const ev of [ "keydown", "mousedown", "touchstart", "pointerdown" ])
    addEventListener(ev, ninaAudioUnlock, { capture: true });

  const send = ev => {
    ninaSentEvents++;
    if (inputRing) globalThis.NinaInputRing.push(inputRing, ev);
    else worker.postMessage({ type: "event", ev });
  };
  const vk = e => {
    const codes = { Escape: 0x1B, Tab: 0x09, Enter: 0x0D, Space: 0x20, Backspace: 0x08, ShiftLeft: 0xA0,
      ShiftRight: 0xA1, ControlLeft: 0xA2, ControlRight: 0xA3, AltLeft: 0xA4, AltRight: 0xA5, CapsLock: 0x14,
      ArrowLeft: 0x25, ArrowUp: 0x26, ArrowRight: 0x27, ArrowDown: 0x28, Insert: 0x2D, Delete: 0x2E, Home: 0x24,
      End: 0x23, PageUp: 0x21, PageDown: 0x22, Backquote: 0xC0, Minus: 0xBD, Equal: 0xBB, BracketLeft: 0xDB,
      BracketRight: 0xDD, Backslash: 0xDC, Semicolon: 0xBA, Quote: 0xDE, Comma: 0xBC, Period: 0xBE, Slash: 0xBF };
    if (codes[e.code]) return codes[e.code];
    if (/^Key[A-Z]$/.test(e.code)) return e.code.charCodeAt(3);
    if (/^Digit[0-9]$/.test(e.code)) return e.code.charCodeAt(5);
    if (/^F([1-9]|1[0-2])$/.test(e.code)) return 0x6F + parseInt(e.code.slice(1), 10);
    if (/^Numpad[0-9]$/.test(e.code)) return 0x60 + parseInt(e.code.slice(6), 10);
    return 0;
  };
  const generic = k => k === 0xA0 || k === 0xA1 ? 0x10 : k === 0xA2 || k === 0xA3 ? 0x11 : k === 0xA4 || k === 0xA5 ? 0x12 : 0;
  const key = down => e => {
    const k = vk(e);
    if (!k) return;
    e.preventDefault();
    if (down) send([8, 1, 0, 0, 0]);  // LithTech ignores input without WM_ACTIVATE
    const g = generic(k);
    if (g) send([down ? 1 : 2, g, 0, 0, 0]);
    send([down ? 1 : 2, k, 0, 0, 0]);
    if (down && e.key.length === 1) send([3, e.key.codePointAt(0), 0, 0, 0]);
  };
  window.addEventListener("keydown", key(true));
  window.addEventListener("keyup", key(false));
  const pos = e => {
    const r = canvas.getBoundingClientRect();
    const px = (e.clientX - r.left) * viewW / r.width;
    const py = (e.clientY - r.top) * viewH / r.height;
    const clamp = (v, hi) => Math.max(0, Math.min(hi - 1, Math.round(v)));
    return [clamp((px - offX) / frameScale, frameW),
            clamp((py - offY) / frameScale, frameH)];
  };
  canvas.addEventListener("mousemove", e => {
    const [x, y] = pos(e);
    send([4, x, y, e.movementX | 0, e.movementY | 0]);
  });
  // HOST_EV_MOUSE_BUTTON uses DirectInput order: 0 left, 1 middle, 2 right.
  const btn = [0, 1, 2, 3, 4];
  canvas.addEventListener("mousedown", e => {
    e.preventDefault(); canvas.focus();
    send([8, 1, 0, 0, 0]);
    send([4, ...pos(e), e.movementX | 0, e.movementY | 0]);
    send([5, btn[e.button] ?? 0, 1, 0, 0]);
  });
  window.addEventListener("mouseup", e => send([5, btn[e.button] ?? 0, 0, 0, 0]));
  canvas.addEventListener("wheel", e => { e.preventDefault(); send([6, e.deltaY < 0 ? 1 : -1, 0, 0, 0]); }, { passive: false });
  canvas.addEventListener("contextmenu", e => e.preventDefault());
  canvas.addEventListener("pointerdown", () => canvas.focus());
  canvas.focus();
  window.addEventListener("focus", () => send([8, 1, 0, 0, 0]));
  window.addEventListener("blur", () => send([8, 0, 0, 0, 0]));

  let lastPresent = 0, changed = performance.now(), reported = false, lastStatsLog = 0, lastAudioLog = 0;
  setInterval(() => {
    const n = Module.uewPresents || 0, now = performance.now();
    if (ninaLastStats && now - lastStatsLog > 5000) {
      lastStatsLog = now;
      const dropped = inputRing ? globalThis.NinaInputRing.stats(inputRing).dropped : 0;
      ninaWorkerStage("input: page sent " + ninaSentEvents + ", guest consumed " +
        (ninaLastStats.consumed | 0) + " (pushed " + (ninaLastStats.pushed | 0) +
        ", dropped " + dropped + ")");
    }
    if (audioRing && now - lastAudioLog > 5000) {
      lastAudioLog = now;
      const a = globalThis.NinaAudioRing.stats(audioRing);
      ninaWorkerStage("audio: queued " + a.queued + " frames, dropped " + a.dropped +
        ", writes " + a.writes + ", context " + (ninaAudio ? ninaAudio.ctx.state : "locked"));
    }
    if (n !== lastPresent) { lastPresent = n; changed = now; reported = false; return; }
    if (!reported && now - changed > 20000) {
      reported = true;
      ninaWorkerStage("no present for 20s; Module.uewPresents=" + n);
    }
  }, 5000);
</script>
'''.replace('__STAMP__', stamp).replace('__WASM_URL__', wasm_expr) \
    .replace('__AUDIO_RING_SOURCE_JSON__', json.dumps(audio_src_path.read_text()))
s = s[:script.start()] + inject + s[script.end():]
page_path.write_text(s)

# Static hosts need the same Content-Encoding as tools/serve_assets.py.
headers_path = web_dir / "_headers"
if headers_path.exists():
    h = headers_path.read_text()
    if "/game.wasm.gz" not in h:
        if not h.endswith("\n"):
            h += "\n"
        h += ("\n/game.wasm.gz\n  Content-Type: application/wasm\n"
              "  Content-Encoding: gzip\n"
              "  Cache-Control: public, max-age=31536000, immutable\n")
        headers_path.write_text(h)
PY

echo 'UEW_ENGINE_SHELL_OK'
