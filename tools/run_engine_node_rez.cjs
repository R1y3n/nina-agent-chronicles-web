#!/usr/bin/env node
/*
 * Boot the lifted Nina engine under Node with the browser's single-REZ VFS.
 * This isolates browser-only failures caused by loose game files being visible
 * in the directory harness but absent from NINA.REZ.  No REZ payload is copied.
 *
 * Usage:
 *   node tools/run_engine_node_rez.cjs \
 *     --web spikes/uewasm/out_engine_v3/web \
 *     --root "../Nina Agent Chronicles"
 */
const fs = require('fs');
const os = require('os');
const path = require('path');
const vm = require('vm');

function args() {
  const a = process.argv.slice(2);
  const out = { web: '', root: '' };
  for (let i = 0; i < a.length; i++) {
    if (a[i] === '--web') out.web = path.resolve(a[++i]);
    if (a[i] === '--root') out.root = path.resolve(a[++i]);
  }
  if (!out.web || !out.root) {
    console.error('usage: run_engine_node_rez.cjs --web <web dir> --root <game dir>');
    process.exit(2);
  }
  return out;
}

const { web, root } = args();
const rezPath = path.join(root, 'NINA.REZ');
if (!fs.existsSync(rezPath)) throw new Error(`NINA.REZ not found: ${rezPath}`);
const rez = fs.readFileSync(rezPath);

// app/rez_files.js expects browser globals; feed its range reads from the
// in-place archive and expose the resulting uewFiles object to game.js.
const browserModule = {};
global.Module = browserModule;
global.window = { uewRezUrl: 'http://127.0.0.1:8082/Nina%20Agent%20Chronicles/NINA.REZ' };
global.location = { search: '' };
global.fetch = async (_url, opts) => {
  const m = /bytes=(\d+)-(\d+)/.exec((opts && opts.headers && opts.headers.Range) || '');
  if (!m) throw new Error('adapter must request a byte range');
  const start = Number(m[1]), end = Number(m[2]);
  const slice = rez.subarray(start, end + 1);
  return {
    ok: true,
    status: 206,
    headers: { get: n => n === 'Content-Range' ? `bytes ${start}-${end}/${rez.length}` : null },
    arrayBuffer: async () => slice.buffer.slice(slice.byteOffset, slice.byteOffset + slice.byteLength),
  };
};
// Mimic a browser's synchronous XHR: responseType is not used, and the body is
// read through x-user-defined responseText. This exercises the exact byte
// recovery path that failed in Chrome.
global.XMLHttpRequest = class {
  open(_method, _url) { this.status = 0; this.response = null; this.responseText = ''; this.headers = {}; }
  getResponseHeader(n) { return this.headers[n] || null; }
  overrideMimeType() {}
  send() {
    const m = /bytes=(\d+)-(\d+)/.exec(this._range || '');
    if (!m) { this.status = 400; return; }
    const start = Number(m[1]), end = Number(m[2]);
    const slice = rez.subarray(start, end + 1);
    this.status = 206;
    this.responseText = Buffer.from(slice).toString('latin1');
    this.response = this.responseText;
    this.headers['Content-Range'] = `bytes ${start}-${end}/${rez.length}`;
  }
  setRequestHeader(name, value) { if (/^range$/i.test(name)) this._range = value; }
};

const adapterSrc = path.resolve(__dirname, '..', 'app', 'rez_files.js');
vm.runInThisContext(fs.readFileSync(adapterSrc, 'utf8'), { filename: adapterSrc });
const defaultsSrc = path.resolve(__dirname, '..', 'app', 'runtime_defaults.js');
if (fs.existsSync(defaultsSrc)) vm.runInThisContext(fs.readFileSync(defaultsSrc, 'utf8'), { filename: defaultsSrc });

const prelude = `
// Share this object with app/rez_files.js, whose heap() falls back to
// Module.HEAPU8 when global HEAPU8 is not visible in its VM context.
var Module = global.Module = {
  arguments: ["--image", "/image.bin", "--root", "/game", "--save", "/save/Nina",
              "--exe", "lithtechreal.exe", "-rez", "NINA.REZ"],
  print: t => process.stdout.write(t + "\\n"),
  printErr: t => process.stderr.write(t + "\\n"),
  uewFiles: global.__NINA_REZ_FILES,
  uewOverlayFiles: global.__NINA_REZ_OVERLAY || {},
};
Object.assign(Module, ${JSON.stringify(process.env.UEW_MODULE_JSON ? JSON.parse(process.env.UEW_MODULE_JSON) : {})});
`;

if (process.env.UEW_OVERLAY) {
  const overlay = {};
  const overlayList = (process.env.UEW_OVERLAY_FILES || 'autoexec.cfg,Profiles/Player_0.txt,FontData.fnt,console.pcx').split(',');
  for (const rel of overlayList) {
    const p = path.join(root, rel);
    if (fs.existsSync(p)) overlay[rel] = new Uint8Array(fs.readFileSync(p));
  }
  global.__NINA_REZ_OVERLAY = overlay;
  browserModule.uewOverlayFiles = overlay;
  console.log(`[node-rez] overlay ${Object.keys(overlay).length} loose config files`);
}

(async () => {
  const F = browserModule.uewFilesFactory();
  await F.initPromise;
  if (process.env.UEW_REZ_TRACE) {
    for (const name of ['lookup', 'list', 'read', 'readSync']) {
      const orig = F[name].bind(F);
      F[name] = (...a) => {
        console.log(`[node-rez] ${name}(${a.map(x => typeof x === 'bigint' ? String(x) : JSON.stringify(x)).join(', ')})`);
        console.log(new Error(`[node-rez] ${name} stack`).stack.split('\n').slice(2, 9).join('\n'));
        return orig(...a);
      };
    }
  }
  console.log(`[node-rez] mounted ${F.files.length - 1} REZ resources`);
  global.__NINA_REZ_FILES = F;
  // host_query_flag() in the generated glue reads the page query string; use
  // it to enable [file] logs without relying on Emscripten's ENV table.
  const qs = [];
  if (process.env.UEW_FILES) qs.push('filetrace=1');
  if (process.env.UEW_TRACEOPEN) qs.push('traceopen=1');
  global.location.search = qs.length ? `?${qs.join('&')}` : '';

  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'nina-engine-node-rez-'));
  const gameSrc = path.join(web, 'game.js');
  if (!fs.existsSync(gameSrc)) throw new Error(`missing ${gameSrc}`);
  let game = fs.readFileSync(gameSrc, 'utf8');
  // app/rez_files.js lives in the outer VM context and cannot see the local
  // `var HEAPU8` inside game.js.  Publish it on the shared Module object each
  // time Emscripten refreshes its memory views.
  game = game.replace('HEAPU8 = new Uint8Array(b);', 'HEAPU8 = new Uint8Array(b); Module.HEAPU8 = HEAPU8;');
  fs.writeFileSync(path.join(tmp, 'game.js'), prelude + game);
  const image = path.join(web, '..', 'image.bin');
  if (fs.existsSync(image)) fs.copyFileSync(image, path.join(tmp, 'image.bin'));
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
})().catch(e => { console.error(e); process.exitCode = 1; });
