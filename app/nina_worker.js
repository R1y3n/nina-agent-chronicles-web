// Worker host for the lifted Nina engine.
//
// The no-Asyncify WASM runtime never yields to JavaScript while the game is
// running.  On the page that stops the browser from compositing, so the canvas
// stays black until a tab switch forces a repaint.  Running the runtime in a
// worker keeps the page's event loop free: completed frames are posted here as
// ImageBitmaps and painted by index.html.
//
// This is a classic worker script.  index.html passes absolute URLs because
// importScripts()/fetch() resolve relative to this script, not to the page.

const pendingEvents = [];
const inputStats = { pushed: 0, consumed: 0 };
const CACHE_KEY = "nina-engine-v3-" + 24; // bump when the WASM part set changes

// Synchronous WASM never returns to the worker event loop, so postMessage
// events are only a fallback.  The page writes the shared ring directly.
let inputRing = null;
let audioRing = null;
function pushInput(ev) {
  if (inputRing && self.NinaInputRing) {
    self.NinaInputRing.push(inputRing, ev);
    return;
  }
  const q = self.Module && self.Module.uewInput ? self.Module.uewInput : pendingEvents;
  q.push(ev);
  inputStats.pushed++;
}
function refreshInputStats() {
  if (!inputRing || !self.NinaInputRing) return;
  const s = self.NinaInputRing.stats(inputRing);
  inputStats.pushed = s.pushed;
  inputStats.consumed = s.consumed;
}

self.onmessage = e => {
  const m = e.data || {};
  if (m.type === "event") {
    pushInput(m.ev);
    return;
  }
  if (m.type !== "init" || self.Module) return;
  start(m);
};

function openModuleDb() {
  return new Promise((resolve, reject) => {
    if (typeof indexedDB === "undefined") { reject(new Error("indexedDB unavailable")); return; }
    const req = indexedDB.open("nina-web-wasm", 1);
    req.onupgradeneeded = () => {
      const db = req.result;
      if (!db.objectStoreNames.contains("modules")) db.createObjectStore("modules");
    };
    req.onsuccess = () => resolve(req.result);
    req.onerror = () => reject(req.error || new Error("indexedDB open failed"));
  });
}

async function loadCachedModule() {
  try {
    const db = await openModuleDb();
    return await new Promise((resolve, reject) => {
      const req = db.transaction("modules", "readonly").objectStore("modules").get(CACHE_KEY);
      req.onsuccess = () => resolve(req.result || null);
      req.onerror = () => reject(req.error || new Error("cache read failed"));
    });
  } catch (e) {
    return null;
  }
}

async function saveCachedModule(module) {
  try {
    const db = await openModuleDb();
    const tx = db.transaction("modules", "readwrite");
    tx.objectStore("modules").put(module, CACHE_KEY);
    tx.oncomplete = () => db.close();
  } catch (e) {
    // Caching is an optimisation, never a boot requirement.
  }
}

// One status message per chunk made the page rewrite the progress element
// thousands of times per second.  Report in 8 MB steps instead.
function makeProgressReporter(post) {
  const step = 8 * 1048576;
  let next = step, last = 0;
  return (got, force = false) => {
    const now = performance.now();
    if (!force && got < next) return;
    if (!force && now - last < 120) { next = got + 1048576; return; }
    last = now;
    next = got + step;
    post("status", `Loading code ${Math.round(got / 1048576)} MB`);
  };
}

// Preferred path: one gzip-encoded application/wasm response.  The browser
// decompresses it straight into WebAssembly.instantiateStreaming, so there is
// no 425 MB ArrayBuffer in the worker and the disk only reads the small file.
async function openSingleWasm(m, report) {
  if (!m.wasmUrl || !self.fetch || !self.TransformStream) return null;
  let res;
  try { res = await fetch(m.wasmUrl, { cache: "no-store" }); }
  catch (e) { return null; }
  if (!res.ok || !res.body) return null;
  const type = (res.headers.get("Content-Type") || "").toLowerCase();
  if (type && !type.includes("application/wasm")) return null;
  const enc = (res.headers.get("Content-Encoding") || "").toLowerCase();
  // A .gz file served without Content-Encoding would be fed to the compiler as
  // gzip bytes.  Fall back to the uncompressed parts in that case.
  if (/\.gz(?:\?|$)/i.test(m.wasmUrl) && !/(gzip|\bgz\b)/.test(enc)) return null;
  let got = 0;
  const counter = new TransformStream({
    transform(chunk, ctl) {
      got += chunk.byteLength || 0;
      report(got);
      ctl.enqueue(chunk);
    },
    flush(ctl) { report(got, true); },
  });
  return new Response(res.body.pipeThrough(counter), {
    headers: { "Content-Type": "application/wasm" },
  });
}

// Backwards-compatible fallback for hosts that do not serve game.wasm.gz.
async function openPartStream(m, report) {
  let got = 0;
  const res = m.parts.map(u => fetch(u));
  const body = new ReadableStream({
    async start(ctl) {
      for (let i = 0; i < res.length; i++) {
        const r = await res[i];
        if (!r.ok || !r.body) throw new Error(`HTTP ${r.status} for ${m.parts[i]}`);
        const rd = r.body.getReader();
        for (;;) {
          const { done: end, value } = await rd.read();
          if (end) break;
          got += value.byteLength || value.length || 0;
          report(got);
          ctl.enqueue(value);
        }
      }
      report(got, true);
      post("status", "Compiling…");
      ctl.close();
    }
  });
  return new Response(body, { headers: { "Content-Type": "application/wasm" } });
}

function start(m) {
  const post = (type, text) => self.postMessage({ type, text: String(text || "") });

  // WebGL2 runs against a private OffscreenCanvas.  The page canvas is a 2D
  // target that only draws ImageBitmaps, so no framebuffer commit is required
  // from the worker's blocked event loop.
  const canvas = new OffscreenCanvas(m.width | 0, m.height | 0);
  self.uewRezUrl = m.rezUrl;

  const M = self.Module = {
    canvas,
    arguments: m.args || [],
    // web_input_init() returns early when this exists, which is exactly what a
    // worker needs: input arrives through postMessage instead of DOM listeners.
    uewInput: pendingEvents,
    uewInputStats: inputStats,
    uewCacheMB: m.cacheMB || 640,
    uewPresent: (bitmap, w, h) => {
      if (bitmap) {
        refreshInputStats();
        self.postMessage({
          type: "present", bitmap, w, h,
          stats: { pushed: inputStats.pushed, consumed: inputStats.consumed },
        }, [bitmap]);
      }
    },
    print: t => post("log", t),
    printErr: t => post("log", t),
    setStatus: t => post("status", t),
    onRuntimeInitialized: () => {
      post("ready", "");
      // A worker never receives a real focus event from the page, but the game
      // waits for one before accepting menu input.
      pushInput([8, 1, 0, 0, 0]);
    },
  };

  for (const level of ["log", "warn", "error"]) {
    const old = console[level] ? console[level].bind(console) : () => {};
    console[level] = (...args) => {
      post("log", args.map(String).join(" "));
      old(...args);
    };
  }

  M.instantiateWasm = (imports, done) => {
    (async () => {
      const cached = await loadCachedModule();
      if (cached) {
        post("status", "Using cached code (fast start)");
        const instance = await WebAssembly.instantiate(cached, imports);
        post("stage", "WASM instantiated from compiled-module cache");
        done(instance, cached);
        return;
      }

      const report = makeProgressReporter(post);
      let response = await openSingleWasm(m, report);
      if (response) post("stage", "WASM streaming from single gzip response");
      else {
        response = await openPartStream(m, report);
        post("stage", "WASM streaming from part fallback");
      }
      const result = await WebAssembly.instantiateStreaming(response, imports);
      await saveCachedModule(result.module);
      post("stage", "WASM compiled, starting runtime");
      done(result.instance, result.module);
    })().catch(e => post("error", (e && e.stack) || String(e)));
    return {};
  };

  try {
    // The input/audio ring helpers must exist before start() attaches the SABs
    // and before game.js calls web_next_event()/js_audio_open().
    if (m.inputRingUrl) importScripts(m.inputRingUrl);
    if (m.audioRingUrl) importScripts(m.audioRingUrl);
    // REZ adapter and runtime defaults are worker-safe (globalThis, not window).
    importScripts(m.defaultsUrl, m.rezUrlScript);
    if (M.uewFilesFactory && !M.uewFiles) M.uewFiles = M.uewFilesFactory();
    if (m.inputSab && self.NinaInputRing) {
      inputRing = self.NinaInputRing.attach(m.inputSab);
      M.uewInputRing = inputRing;
    }
    M.uewAudioSab = m.audioSab || null;
    if (m.audioSab && self.NinaAudioRing) {
      audioRing = self.NinaAudioRing.attach(m.audioSab);
      M.uewAudioRing = audioRing;
      if (audioRing) post("stage", "audio: shared PCM ring attached (" + audioRing.cap + " frames)");
    }

    importScripts(m.gameJs);

    // Emscripten's generated findEventTarget() looks up selector strings in
    // this top-level table.  Point "#canvas" at the private OffscreenCanvas so
    // emscripten_webgl_create_context() and get_canvas_element_size() work.
    if (typeof specialHTMLTargets !== "undefined") specialHTMLTargets["#canvas"] = canvas;
    post("stage", "worker glue loaded");
  } catch (e) {
    post("error", (e && e.stack) || String(e));
  }
}
