// Nina single-REZ VFS for the UEWASM browser shell.
//
// The engine is launched with `-rez NINA.REZ` only.  The shrunk archive in the
// original install contains the whole game; this adapter exposes both the
// archive file itself and its entries through the Module.uewFiles API used by
// vendor/UEWASM/runtime/web/uew_host.js.  Payloads are read with HTTP byte
// ranges from the original file, so no REZ data is copied into nina_web/.
//
// Load this classic script before game.js and define globalThis.uewRezUrl.  It
// installs Module.uewFilesFactory, which uew_files.js honours.  globalThis is
// used so the same adapter works in the page and in the worker build.

(() => {
  const BLOCK = 1 << 20;
  const decoder = new TextDecoder("windows-1252");
  // A server that ignores Range returns the whole archive for every request.
  // Keep that one response so a relative ?rez= URL cannot turn 155 directory
  // blocks into 155 full downloads.
  const fullCache = new Map();

  function norm(p) {
    let s = String(p).replace(/\\/g, "/");
    if (/^[A-Za-z]:/.test(s)) s = s.slice(2);
    s = s.replace(/^\/+/, "");
    // The shell mounts the install as /game. Both "/game" and "/game/" mean
    // the archive root; stripping the trailing slash first used to leave
    // "game", so FindFirstFile("NINA.REZ") saw an empty root and the engine
    // exited before any resources could be read.
    if (/^game(?:\/|$)/i.test(s)) s = s.slice(4);
    return s.replace(/^\/+/, "").replace(/\/+$/, "").toLowerCase();
  }

  function fullResponse(url, buffer, total, start, end, status) {
    // A 200 carrying more bytes than requested means Range was ignored.
    if (status !== 200 || buffer.byteLength <= end - start) return { buffer, total };
    fullCache.set(url, buffer);
    return { buffer: buffer.slice(start, end), total: total || buffer.byteLength };
  }

  async function fetchRange(url, start, end) {
    const cached = fullCache.get(url);
    if (cached) return { buffer: cached.slice(start, end), total: cached.byteLength };
    const r = await fetch(url, { headers: { Range: `bytes=${start}-${end - 1}` } });
    if (!r.ok && r.status !== 206) throw new Error(`HTTP ${r.status} fetching ${url}`);
    const totalMatch = /bytes\s+\d+-\d+\/(\d+)/.exec(r.headers.get("Content-Range") || "");
    const total = totalMatch ? +totalMatch[1] : 0;
    const buf = await r.arrayBuffer();
    return fullResponse(url, buf, total, start, end, r.status);
  }

  // Sync XHR in a window cannot set responseType="arraybuffer": Chrome throws
  // "synchronous XMLHttpRequests do not support timeout and responseType".
  // x-user-defined keeps all 256 byte values intact in responseText; mask off
  // the mapping's high bits to recover the original bytes.
  function bytesFromText(text) {
    const out = new Uint8Array(text.length);
    for (let i = 0; i < text.length; i++) out[i] = text.charCodeAt(i) & 0xff;
    return out.buffer;
  }

  // The synchronous no-Asyncify build reads REZ blocks from WASM main-thread
  // calls. A synchronous XHR is slow but keeps the WASM small and portable;
  // the range server's 1 MB blocks keep each request cheap.
  function fetchRangeSync(url, start, end) {
    const cached = fullCache.get(url);
    if (cached) return { buffer: cached.slice(start, end), total: cached.byteLength };
    const x = new XMLHttpRequest();
    x.open("GET", url, false);
    x.setRequestHeader("Range", `bytes=${start}-${end - 1}`);
    if (typeof x.overrideMimeType === "function") x.overrideMimeType("text/plain; charset=x-user-defined");
    x.send(null);
    if (x.status !== 200 && x.status !== 206) throw new Error(`HTTP ${x.status} fetching ${url}`);
    const totalMatch = /bytes\s+\d+-\d+\/(\d+)/.exec(x.getResponseHeader("Content-Range") || "");
    const total = totalMatch ? +totalMatch[1] : 0;
    let buffer;
    if (x.response instanceof ArrayBuffer) buffer = x.response;
    else if (typeof x.responseText === "string" && x.responseText.length) buffer = bytesFromText(x.responseText);
    else throw new Error(`no response bytes for ${url}`);
    return fullResponse(url, buffer, total, start, end, x.status);
  }

  function parseHeader(dv) {
    if (dv.byteLength < 168) throw new Error("file is shorter than a REZ header");
    if (dv.getUint8(0) !== 0x0d || dv.getUint8(1) !== 0x0a ||
        dv.getUint8(62) !== 0x0d || dv.getUint8(63) !== 0x0a ||
        dv.getUint8(124) !== 0x0d || dv.getUint8(125) !== 0x0a) {
      throw new Error("bad REZ CR/LF framing");
    }
    if (dv.getUint8(126) !== 0x1a) throw new Error("unsupported REZ framing byte");
    const version = dv.getUint32(127, true);
    if (version !== 1) throw new Error(`unsupported REZ version ${version}`);
    const names = ["rootPos", "rootSize", "rootTime", "nextWrite", "time",
                   "largestKeyArray", "largestDirName", "largestResName", "largestComment"];
    const h = {};
    names.forEach((n, i) => { h[n] = dv.getUint32(131 + 4 * i, true); });
    return h;
  }

  function cstr(dv, off, end) {
    let i = off;
    while (i < end && dv.getUint8(i) !== 0) i++;
    if (i >= end) throw new Error(`unterminated REZ string at ${off}`);
    return { text: decoder.decode(new Uint8Array(dv.buffer, dv.byteOffset + off, i - off)), next: i + 1 };
  }

  function extFrom(buf, off) {
    let s = "";
    for (let i = 0; i < 4; i++) {
      if (!buf[off + i]) break;
      s += String.fromCharCode(buf[off + i]);
    }
    return [...s].reverse().join("");
  }

  function normComponent(s) {
    return String(s).replace(/\\/g, "/").split("/").filter(Boolean).pop().toUpperCase();
  }

  Module.uewFilesFactory = function () {
    const url = globalThis.uewRezUrl || Module.uewRezUrl ||
      "http://127.0.0.1:8082/Nina%20Agent%20Chronicles/NINA.REZ";
    const F = {
      url, files: [], byPath: new Map(), byId: new Map(), dirs: new Map([[ "", new Map() ]]),
      cache: new Map(), pending: new Map(), failed: new Set(), cacheBytes: 0,
      cacheMax: (new URLSearchParams(location.search).get("cachemb") || Module.uewCacheMB || 640) << 20,
      fetched: 0,
    };

    Module.uewWake = () => { const w = Module.uewIdleWake; if (Module.uewIdleWake) { Module.uewIdleWake = null; w(); } };

    function addFile(rel, size, mtime, src) {
      const f = { id: F.files.length + 1, path: rel, size: size >>> 0, mtime: mtime >>> 0, src };
      F.files.push(f);
      F.byPath.set(norm(rel), f);
      F.byId.set(f.id, f);
      const parts = rel.split("/");
      let parent = "";
      for (let i = 0; i < parts.length; i++) {
        let d = F.dirs.get(norm(parent));
        if (!d) { d = new Map(); F.dirs.set(norm(parent), d); }
        if (!d.has(parts[i])) d.set(parts[i], i === parts.length - 1 ? f : { dir: true });
        parent = parent ? parent + "/" + parts[i] : parts[i];
      }
    }

    async function init() {
      const head = await fetchRange(url, 0, 168);
      const header = parseHeader(new DataView(head.buffer));
      const total = head.total || head.buffer.byteLength;
      addFile("NINA.REZ", total, header.time >>> 0, { pos: 0, size: total });

      const stack = [[header.rootPos, header.rootSize, []]];
      const seen = new Set();
      let blocks = 0;
      while (stack.length) {
        const [pos, size, parts] = stack.pop();
        if (!size || seen.has(pos)) continue;
        seen.add(pos);
        const { buffer } = await fetchRange(url, pos, pos + size);
        const dv = new DataView(buffer);
        const bytes = new Uint8Array(buffer);
        blocks++;
        let i = 0;
        while (i + 16 <= size) {
          const etype = dv.getUint32(i, true), epos = dv.getUint32(i + 4, true);
          const esize = dv.getUint32(i + 8, true), etime = dv.getUint32(i + 12, true);
          i += 16;
          if (etype === 1) {
            const name = cstr(dv, i, size); i = name.next;
            stack.push([epos, esize, [...parts, normComponent(name.text)]]);
            continue;
          }
          if (i + 12 > size) throw new Error("truncated REZ resource header");
          const ext = extFrom(bytes, i + 4), keyCount = dv.getUint32(i + 8, true);
          i += 12;
          const name = cstr(dv, i, size); i = name.next;
          const desc = cstr(dv, i, size); i = desc.next;
          i += 4 * keyCount;
          if (i > size) throw new Error("bad REZ key array");
          const leaf = normComponent(name.text) + (ext ? "." + ext.toUpperCase() : "");
          addFile([...parts, leaf].join("/"), esize, etime, { pos: epos, size: esize });
        }
      }
      // Runtime-generated defaults. These are tiny text/config files that the
      // original install keeps loose; the compact archive omits them, and the
      // engine otherwise opens an empty path and hangs before Game initialized.
      // Payloads come from memory (base64 in runtime_defaults.js or an explicit
      // Module.uewOverlayFiles map), never from disk or from NINA.REZ payloads.
      const defaults = Object.assign({}, globalThis.uewRuntimeDefaults || {}, Module.uewRuntimeDefaults || {}, Module.uewOverlayFiles || {});
      for (const [p, raw] of Object.entries(defaults)) {
        let bytes;
        if (raw instanceof Uint8Array) bytes = raw;
        else if (typeof raw === "string") {
          const bin = atob(raw);
          bytes = new Uint8Array(bin.length);
          for (let i = 0; i < bin.length; i++) bytes[i] = bin.charCodeAt(i);
        } else bytes = new Uint8Array(raw);
        addFile(p, bytes.length, 0, { data: bytes });
      }
      console.log(`[rez] NINA.REZ mounted: ${F.files.length - 1} resources in ${blocks} directory blocks, ${(total / 1048576).toFixed(1)} MB`);
    }

    F.initPromise = init().catch(e => {
      console.error("[rez] mount failed: " + e.message);
      throw e;
    });

    Module.preRun = [].concat(Module.preRun || []);
    Module.preRun.push(() => {
      addRunDependency("nina-rez");
      F.initPromise.catch(() => {}).finally(() => removeRunDependency("nina-rez"));
    });

    F.lookup = p => {
      const k = norm(p);
      return F.byPath.get(k) || (F.dirs.has(k) ? { dir: true, id: -1, size: 0, mtime: 0 } : null);
    };

    F.list = p => {
      const d = F.dirs.get(norm(p));
      if (!d) return null;
      let s = "";
      for (const [name, e] of d) s += `${name}\t${e.dir ? 1 : 0}\t${e.size || 0}\t${e.mtime || 0}\n`;
      return s;
    };

    const key = (f, b) => f.id * 1048576 + b;
    function put(k, buf) {
      if (F.cache.has(k)) return;
      F.cache.set(k, buf);
      F.cacheBytes += buf.byteLength;
      while (F.cacheBytes > F.cacheMax) {
        const first = F.cache.entries().next().value;
        F.cache.delete(first[0]);
        F.cacheBytes -= first[1].byteLength;
      }
    }
    function overlayBlock(f, b) {
      if (!f.src || !f.src.data) return null;
      const start = b * BLOCK;
      return f.src.data.subarray(start, Math.min(f.size, start + BLOCK));
    }
    function block(f, b) {
      const k = key(f, b);
      if (f.src && f.src.data) return Promise.resolve(overlayBlock(f, b));
      if (F.cache.has(k)) return Promise.resolve(F.cache.get(k));
      if (F.pending.has(k)) return F.pending.get(k);
      const start = f.src.pos + b * BLOCK;
      const end = Math.min(f.src.pos + f.size, start + BLOCK);
      if (start >= end) return Promise.resolve(new Uint8Array(0));
      const p = fetchRange(url, start, end).then(({ buffer }) => {
        F.pending.delete(k); F.failed.delete(k);
        const v = new Uint8Array(buffer);
        put(k, v);
        F.fetched++;
        Module.uewWake();
        return v;
      }, e => {
        F.pending.delete(k); F.failed.add(k);
        console.error(`[rez] range read failed: ${e.message}`);
        Module.uewWake();
        throw e;
      });
      F.pending.set(k, p);
      return p;
    }
    function blocksFor(f, off, len) {
      const b0 = Math.floor(off / BLOCK), b1 = Math.floor((off + len - 1) / BLOCK), out = [];
      for (let b = b0; b <= b1; b++) out.push(b);
      return { b0, out };
    }
    function heap() { return typeof HEAPU8 !== "undefined" ? HEAPU8 : Module.HEAPU8; }

    F.readCached = (id, off, len, dst) => {
      if (!len) return 0;
      const f = F.byId.get(id);
      if (!f || off >= f.size) return 0;
      len = Math.min(len, f.size - off);
      const { b0, out } = blocksFor(f, off, len);
      const bufs = [];
      for (const b of out) {
        const v = overlayBlock(f, b) || F.cache.get(key(f, b));
        if (!v) return -1;
        bufs.push(v);
      }
      let done = 0;
      for (let i = 0; i < bufs.length; i++) {
        const s = i ? 0 : off - b0 * BLOCK, n = Math.min(bufs[i].length - s, len - done);
        heap().set(bufs[i].subarray(s, s + n), (dst >>> 0) + done);
        done += n;
      }
      return done;
    };

    F.start = (id, off, len) => {
      const f = F.byId.get(id);
      if (!f || !len) return;
      for (const b of blocksFor(f, off, Math.min(len, f.size - off)).out) block(f, b).catch(() => {});
    };

    F.ready = (id, off, len) => {
      const f = F.byId.get(id);
      if (!f || !len) return 1;
      for (const b of blocksFor(f, off, Math.min(len, f.size - off)).out) {
        const k = key(f, b);
        if (F.failed.has(k)) return 1;
        if (!F.cache.has(k)) return 0;
      }
      return 1;
    };

    F.read = async (id, off, len, dst) => {
      const f = F.byId.get(id);
      if (!f || off >= f.size) return 0;
      len = Math.min(len, f.size - off);
      const { b0, out } = blocksFor(f, off, len);
      try {
        const bufs = await Promise.all(out.map(b => block(f, b)));
        let done = 0;
        for (let i = 0; i < bufs.length; i++) {
          const s = i ? 0 : off - b0 * BLOCK, n = Math.min(bufs[i].length - s, len - done);
          heap().set(bufs[i].subarray(s, s + n), (dst >>> 0) + done);
          done += n;
        }
        return done;
      } catch (e) {
        return -1;
      }
    };

    // No-Asyncify path: used by uew_rf_read when the runtime was compiled with
    // UEW_NO_ASYNC. The index is already mounted by preRun, so a miss can be
    // filled with one synchronous byte-range request.
    F.readSync = (id, off, len, dst) => {
      if (!len) return 0;
      const f = F.byId.get(id);
      if (!f || off >= f.size) return 0;
      len = Math.min(len, f.size - off);
      const d = typeof dst === "bigint" ? Number(dst) : dst >>> 0;
      const { b0, out } = blocksFor(f, off, len);
      const bufs = [];
      for (const b of out) {
        const k = key(f, b);
        let v = overlayBlock(f, b) || F.cache.get(k);
        if (!v) {
          try {
            const start = f.src.pos + b * BLOCK;
            const end = Math.min(f.src.pos + f.size, start + BLOCK);
            const { buffer } = fetchRangeSync(url, start, end);
            v = new Uint8Array(buffer);
            put(k, v);
            F.fetched++;
          } catch (e) {
            console.error(`[rez] sync range read failed: ${f.path} off=${off} len=${len} block=${b} bytes=${start}-${end}: ${e.message}`);
            return -1;
          }
        }
        bufs.push(v);
      }
      let done = 0;
      for (let i = 0; i < bufs.length; i++) {
        const s = i ? 0 : off - b0 * BLOCK;
        const n = Math.min(bufs[i].length - s, len - done);
        heap().set(bufs[i].subarray(s, s + n), d + done);
        done += n;
      }
      return done;
    };

    F.report = () => [`${F.fetched} REZ blocks fetched`, `${F.cache.size} cached`, `${F.files.length} virtual files`].join("\n");
    return F;
  };
})();
