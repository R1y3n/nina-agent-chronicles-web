#!/usr/bin/env node
/*
 * Boot the lifted Nina engine under Node with real game files behind the
 * browser shell's uewFiles interface. No game data is copied into nina_web.
 *
 * Usage:
 *   node tools/run_engine_node.cjs \
 *     --web spikes/uewasm/out_engine_v3/web \
 *     --root "../Nina Agent Chronicles"
 */
const fs = require('fs');
const os = require('os');
const path = require('path');

function args() {
  const a = process.argv.slice(2);
  const out = { web: '', root: '' };
  for (let i = 0; i < a.length; i++) {
    if (a[i] === '--web') out.web = path.resolve(a[++i]);
    if (a[i] === '--root') out.root = path.resolve(a[++i]);
  }
  if (!out.web || !out.root) {
    console.error('usage: run_engine_node.cjs --web <web dir> --root <game dir>');
    process.exit(2);
  }
  return out;
}

const { web, root } = args();
if (!fs.existsSync(root)) throw new Error(`game root not found: ${root}`);

// Build a case-insensitive host file index. Guest paths arrive as /game/...;
// strip that prefix and resolve against --root. Keys always use '/' and are
// lowercase, matching the native REZ/VFS lookup rules.
const files = new Map();
const dirs = new Set(['']);
function walk(abs, rel) {
  for (const ent of fs.readdirSync(abs, { withFileTypes: true })) {
    const childRel = rel ? `${rel}/${ent.name}` : ent.name;
    const key = childRel.toLowerCase();
    if (ent.isDirectory()) {
      dirs.add(key);
      walk(path.join(abs, ent.name), childRel);
    } else if (ent.isFile()) {
      const st = fs.statSync(path.join(abs, ent.name));
      files.set(key, { id: files.size + 1, abs: path.join(abs, ent.name), size: st.size, mtime: Math.floor(st.mtimeMs / 1000), fd: null });
    }
  }
}
walk(root, '');

function normalize(p) {
  return String(p).replace(/\\/g, '/').replace(/^\/+/, '').replace(/^\/?game\//i, '').toLowerCase();
}

const prelude = `
${(process.env.UEW_FILES || process.env.UEW_TRACEOPEN) ? `var location = { search: "?${[process.env.UEW_FILES ? 'filetrace=1' : '', process.env.UEW_TRACEOPEN ? 'traceopen=1' : ''].filter(Boolean).join('&')}" };` : ''}
var Module = {
  arguments: ["--image", "image.bin", "--root", "/game", "--save", "save", "--exe", "lithtechreal.exe",
              "-rez", "NINA.REZ"],
  print: t => process.stdout.write(t + "\\n"),
  printErr: t => process.stderr.write(t + "\\n"),
  onRuntimeInitialized: () => { if (process.env.UEW_TRACE && Module._uew_set_trace) Module._uew_set_trace(1); },
  uewFiles: (() => {
    const FILES = ${JSON.stringify([...files.entries()].map(([k, f]) => [k, { id: f.id, abs: f.abs, size: f.size, mtime: f.mtime }]))};
    const DIRS = new Set(${JSON.stringify([...dirs])});
    const index = new Map(FILES);
    const byId = new Map(FILES.map(([k, f]) => [f.id, f]));
    const fds = new Map();
    const norm = ${normalize.toString()};
    function fdFor(f) {
      let fd = fds.get(f.id);
      if (fd === undefined) { fd = require('fs').openSync(f.abs, 'r'); fds.set(f.id, fd); }
      return fd;
    }
    return {
      lookup(p) {
        const k = norm(p);
        if (DIRS.has(k)) return { dir: true, id: -1, size: 0, mtime: 0 };
        const f = index.get(k);
        return f ? { dir: false, id: f.id, size: f.size, mtime: f.mtime } : null;
      },
      list(p) {
        const k = norm(p);
        const prefix = k ? k + '/' : '';
        const out = [];
        const seen = new Set();
        for (const [key, f] of index) {
          if (!key.startsWith(prefix)) continue;
          const rest = key.slice(prefix.length);
          const slash = rest.indexOf('/');
          const name = slash < 0 ? rest : rest.slice(0, slash);
          if (!name || seen.has(name)) continue;
          seen.add(name);
          out.push(name + '\\t' + (slash < 0 ? 0 : 1) + '\\t' + (slash < 0 ? f.size : 0) + '\\t' + (slash < 0 ? f.mtime : 0) + '\\n');
        }
        for (const key of DIRS) {
          if (!key.startsWith(prefix)) continue;
          const rest = key.slice(prefix.length);
          if (!rest || rest.includes('/')) continue;
          if (!seen.has(rest)) { seen.add(rest); out.push(rest + '\\t1\\t0\\t0\\n'); }
        }
        return out.join('');
      },
      readCached(id, off, len, dst) {
        const f = byId.get(id);
        if (!f || dst >>> 0 !== dst) return -1;
        const n = Math.min(len, Math.max(0, f.size - off));
        if (!n) return 0;
        return require('fs').readSync(fdFor(f), HEAPU8, dst >>> 0, n, off);
      },
      ready() { return true; },
      start() {},
      async read(id, off, len, dst) {
        return this.readCached(id, off, len, dst);
      },
      readSync(id, off, len, dst) {
        return this.readCached(id, off, len, dst);
      },
    };
  })(),
};
Object.assign(Module, ${JSON.stringify(process.env.UEW_MODULE_JSON ? JSON.parse(process.env.UEW_MODULE_JSON) : {})});
`;

const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'nina-engine-node-'));
const gameSrc = path.join(web, 'game.js');
if (!fs.existsSync(gameSrc)) throw new Error(`missing ${gameSrc}`);
fs.writeFileSync(path.join(tmp, 'game.js'), prelude + fs.readFileSync(gameSrc, 'utf8'));
const image = path.join(web, '..', 'image.bin');
if (fs.existsSync(image)) fs.copyFileSync(image, path.join(tmp, 'image.bin'));
// Node needs one contiguous game.wasm. Keep it in the build tree (not /tmp,
// which is a small tmpfs) and reuse it across runs. The browser uses parts.
const combined = path.join(web, 'game.wasm.node');
if (!fs.existsSync(combined) || fs.statSync(combined).size !==
    fs.readdirSync(web).filter(n => /^game\.wasm\.\d+$/.test(n))
      .reduce((n, p) => n + fs.statSync(path.join(web, p)).size, 0)) {
  const parts = fs.readdirSync(web).filter(n => /^game\.wasm\.\d+$/.test(n))
    .sort((a, b) => Number(a.split('.').pop()) - Number(b.split('.').pop()));
  const fd = fs.openSync(combined, 'w');
  for (const p of parts) fs.writeSync(fd, fs.readFileSync(path.join(web, p)));
  fs.closeSync(fd);
}
fs.symlinkSync(combined, path.join(tmp, 'game.wasm'));
process.chdir(tmp);
require(path.join(tmp, 'game.js'));
