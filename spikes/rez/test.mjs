import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import path from "node:path";
import { normPath, parseRezIndex, readItem } from "../../app/rez.mjs";

const here = path.dirname(fileURLToPath(import.meta.url));
const repo = path.resolve(here, "../../..");
// The compact in-scope archive is the only REZ the browser build launches with.
const ninaPath = path.join(repo, "Nina Agent Chronicles/NINA.REZ");
const ninaBuffer = readFileSync(ninaPath);
const nina = parseRezIndex(Uint8Array.from(ninaBuffer).buffer);

assert.equal(nina.header.version, 1);
assert.equal(nina.directoryBlocks, 155);
assert.equal(nina.items.size, 1918);

const cshell = nina.items.get("CSHELL.DLL");
assert.ok(cshell);
assert.equal(cshell.ext, "DLL");
assert.equal(cshell.pos, 98472);
assert.equal(cshell.size, 2039808);

const aibutes = nina.items.get(normPath("attributes\\aibutes.TXT"));
assert.ok(aibutes);
assert.equal(aibutes.pos, 5465472);
assert.equal(aibutes.size, 51455);

const title = nina.items.get("INTERFACE/MENUS/TITLE_NINA.PCX");
assert.ok(title);
assert.equal(title.pos, 11873588);
assert.equal(title.size, 17217);
assert.equal(nina.items.get("INTERFACE/MENUS/NEW_GAME_N.PCX").size, 4379);
assert.equal(nina.items.get("MISSING/THING.PCX"), undefined);

assert.equal(
  normPath("/INTERFACE/MENUS/NEW_GAME_N.PCX"),
  normPath("Interface\\Menus\\New_Game_N.pcx"),
);

// Verify payload bytes against the extracted tree without copying game data.
const extracted = readFileSync(path.join(repo, "NINA/INTERFACE/MENUS/TITLE_NINA.PCX"));
const fromRez = readItem(Uint8Array.from(ninaBuffer).buffer, title, 0, 32);
assert.deepEqual([...fromRez], [...extracted.subarray(0, 32)]);

console.log("REZ_JS_TEST_OK");
console.log(`NINA: ${nina.directoryBlocks} blocks, ${nina.items.size} resources`);
