#!/usr/bin/env node
// Browser-free verification for the Phase 1 textured-quad data path:
// REZ index -> byte range -> PCX decoder -> exact RGBA pixels.
import fs from "node:fs";
import crypto from "node:crypto";
import { parseRezIndex, normPath, readItem } from "../../app/rez.mjs";
import { decodePcx } from "../../app/pcx.mjs";

const rez = "/home/hp/proj/git/nina/Nina Agent Chronicles/NINA.REZ";
const buf = fs.readFileSync(rez);
const ab = buf.buffer.slice(buf.byteOffset, buf.byteOffset + buf.byteLength);
const index = parseRezIndex(ab);
const vectors = [
  ["INTERFACE/MENUS/TITLE_NINA.PCX", 11873588, 17217, 213, 104,
   "474954cf45f8d514d0735338f3363acfdebc975d4edfca3f36f8f8da47b4338a"],
  ["INTERFACE/MENUS/NEW_GAME_N.PCX", 11277581, 4379, 213, 27,
   "daa4448887f9793ef077c9d0240f9abd2e0fb86523a831bcacd08dc65b09c709"],
];

for (const [name, pos, size, w, h, sha] of vectors) {
  const item = index.items.get(normPath(name));
  if (!item) throw new Error(`${name}: missing from index`);
  if (item.pos !== pos || item.size !== size) {
    throw new Error(`${name}: offset/size ${item.pos}/${item.size} != ${pos}/${size}`);
  }
  const image = decodePcx(readItem(ab, item));
  if (image.width !== w || image.height !== h) {
    throw new Error(`${name}: geometry ${image.width}x${image.height} != ${w}x${h}`);
  }
  const got = crypto.createHash("sha256").update(image.rgba).digest("hex");
  if (got !== sha) throw new Error(`${name}: RGBA sha256 ${got} != ${sha}`);
  console.log(`PCX_OK ${name} ${w}x${h} sha256=${got.slice(0, 12)}`);
}
console.log("REZ_QUAD_DATA_TEST_OK");
