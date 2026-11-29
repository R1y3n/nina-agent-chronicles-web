#!/usr/bin/env node
/*
 * Browser-free check of the browser VFS adapter. It loads the real
 * app/rez_files.js in Node, serves byte ranges from the compact NINA.REZ in
 * place, and verifies that the engine-facing uewFiles API mounts and reads it.
 */
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');

const root = path.resolve(__dirname, '..');          // nina_web/
const gameRoot = path.resolve(root, '..');           // repository root
const rezPath = path.join(gameRoot, 'Nina Agent Chronicles', 'NINA.REZ');
const data = fs.readFileSync(rezPath);

global.Module = {};
global.window = { uewRezUrl: 'http://127.0.0.1:8082/Nina%20Agent%20Chronicles/NINA.REZ' };
global.location = { search: '' };
global.HEAPU8 = new Uint8Array(4096);
global.fetch = async (_url, opts) => {
  const m = /bytes=(\d+)-(\d+)/.exec(opts && opts.headers && opts.headers.Range || '');
  assert.ok(m, 'adapter must request a byte range');
  const start = Number(m[1]), end = Number(m[2]);
  const slice = data.subarray(start, end + 1);
  return {
    ok: true,
    status: 206,
    headers: { get: name => name === 'Content-Range' ? `bytes ${start}-${end}/${data.length}` : null },
    arrayBuffer: async () => slice.buffer.slice(slice.byteOffset, slice.byteOffset + slice.byteLength),
  };
};

vm.runInThisContext(
  fs.readFileSync(path.join(root, 'app', 'rez_files.js'), 'utf8'),
  { filename: 'app/rez_files.js' },
);

(async () => {
  const F = global.Module.uewFilesFactory();
  assert.ok(F, 'uewFilesFactory did not return a VFS');
  await F.initPromise;

  assert.equal(F.files.length - 1, 1918, 'resource count');
  assert.ok(F.lookup('nina.rez'), 'archive itself must be visible to the engine');
  assert.ok(F.lookup('interface\\menus\\title_nina.pcx'), 'backslash path lookup');

  const cshell = F.lookup('CSHELL.DLL');
  assert.equal(cshell.size, 2039808);
  assert.equal(await F.read(cshell.id, 0, 2, 0), 2);
  assert.deepEqual([...global.HEAPU8.subarray(0, 2)], [0x4d, 0x5a]);

  const title = F.lookup('INTERFACE/MENUS/TITLE_NINA.PCX');
  assert.equal(title.size, 17217);
  assert.equal(await F.read(title.id, 0, 16, 0), 16);
  assert.equal(Buffer.from(global.HEAPU8.subarray(0, 16)).toString('hex'),
               data.subarray(11873588, 11873604).toString('hex'));

  console.log('REZ_FILES_ADAPTER_OK');
  console.log(`mounted ${F.files.length - 1} resources through ${F.report()}`);
})().catch(e => { console.error(e); process.exitCode = 1; });
