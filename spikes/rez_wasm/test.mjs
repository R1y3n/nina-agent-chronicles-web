import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import path from "node:path";
import createModule from "./index.js";
import { normPath, parseRezIndex } from "../../app/rez.mjs";

const here = path.dirname(fileURLToPath(import.meta.url));
const repo = path.resolve(here, "../../..");
const ninaPath = path.join(repo, "Nina Agent Chronicles/NINA.REZ");
const bytes = Uint8Array.from(readFileSync(ninaPath));

const index = parseRezIndex(bytes.buffer);
const cshell = index.items.get("CSHELL.DLL");
assert.ok(cshell);
const aibutes = index.items.get(normPath("attributes\\aibutes.TXT"));
assert.ok(aibutes);

globalThis.__NINA_REZ_ARCHIVES = [bytes];
const Module = await createModule();

assert.equal(Module._rez_static_capacity(), 64);
assert.equal(Module._rez_read_into_static(0, cshell.pos, 0, 2), 2);
const mz = Module.HEAPU8.slice(
  Module._rez_static_ptr(),
  Module._rez_static_ptr() + 2,
);
assert.deepEqual([...mz], [0x4d, 0x5a]);

assert.equal(Module._rez_read_into_static(0, aibutes.pos, 0, 4), 4);
const txtHead = Module.HEAPU8.slice(
  Module._rez_static_ptr(),
  Module._rez_static_ptr() + 4,
);
assert.ok(txtHead.length === 4);

assert.equal(Module._rez_read_into_static(0, cshell.pos, 0, 65), 0);
assert.equal(Module._rez_read_into_static(1, cshell.pos, 0, 2), 0);
assert.equal(Module._rez_read_into_static(0, bytes.length - 1, 0, 4), 1);

console.log("REZ_WASM_TEST_OK");
console.log(`CSHELL.DLL first bytes: ${[...mz].map(b => b.toString(16)).join(" ")}`);
