// REZ v1 index reader shared by the browser VFS spike and Node tests.
// Reads only header and directory blocks; resource payloads stay in the source file.

const decoder = new TextDecoder("windows-1252");

export function normComponent(s) {
  return String(s).replace(/\\/g, "/").split("/").filter(Boolean).pop().toUpperCase();
}

export function normPath(s) {
  let p = String(s).replace(/\\/g, "/");
  if (p.length >= 2 && p[1] === ":") p = p.slice(2);
  return p.split("/").filter(c => c !== "" && c !== ".").join("/").toUpperCase();
}

function cstr(dv, off, end) {
  let i = off;
  while (i < end && dv.getUint8(i) !== 0) i++;
  if (i >= end) throw new Error(`unterminated string at ${off}`);
  const text = decoder.decode(new Uint8Array(dv.buffer, dv.byteOffset + off, i - off));
  return { text, next: i + 1 };
}

function extFromType(buf, off) {
  let s = "";
  for (let i = 0; i < 4; i++) {
    const b = buf[off + i];
    if (!b) break;
    s += String.fromCharCode(b);
  }
  return [...s].reverse().join("");
}

export function parseRezHeader(dv) {
  if (dv.byteLength < 168) throw new Error("file is shorter than a REZ header");
  if (dv.getUint8(0) !== 0x0d || dv.getUint8(1) !== 0x0a) throw new Error("bad first CR/LF");
  if (dv.getUint8(62) !== 0x0d || dv.getUint8(63) !== 0x0a) throw new Error("bad second CR/LF");
  if (dv.getUint8(124) !== 0x0d || dv.getUint8(125) !== 0x0a) throw new Error("bad third CR/LF");
  if (dv.getUint8(126) !== 0x1a) {
    throw new Error(`unsupported REZ framing byte 0x${dv.getUint8(126).toString(16)}`);
  }
  const version = dv.getUint32(127, true);
  if (version !== 1) throw new Error(`unsupported REZ version ${version}`);
  const names = [
    "rootPos", "rootSize", "rootTime", "nextWrite", "time",
    "largestKeyArray", "largestDirName", "largestResName", "largestComment",
  ];
  const header = { version, sorted: dv.getUint8(167) };
  names.forEach((name, i) => { header[name] = dv.getUint32(131 + 4 * i, true); });
  return header;
}

export function parseRezIndex(buffer) {
  const dv = new DataView(buffer);
  const header = parseRezHeader(dv);
  const bytes = new Uint8Array(buffer);
  const stack = [[header.rootPos, header.rootSize, []]];
  const seen = new Set();
  const items = new Map();
  let directoryBlocks = 0;

  while (stack.length) {
    const [pos, size, parts] = stack.pop();
    if (seen.has(pos)) continue;
    seen.add(pos);
    directoryBlocks++;
    const end = pos + size;
    if (end > dv.byteLength) throw new Error(`directory block ${pos}..${end} is outside the file`);
    let i = pos;
    while (i < end) {
      if (i + 16 > end) throw new Error(`truncated entry header at ${i}`);
      const etype = dv.getUint32(i, true);
      const epos = dv.getUint32(i + 4, true);
      const esize = dv.getUint32(i + 8, true);
      const etime = dv.getUint32(i + 12, true);
      i += 16;
      if (etype === 1) {
        const name = cstr(dv, i, end);
        i = name.next;
        stack.push([epos, esize, [...parts, normComponent(name.text)]]);
        continue;
      }
      if (i + 12 > end) throw new Error(`truncated resource header at ${i}`);
      const id = dv.getUint32(i, true);
      const ext = extFromType(bytes, i + 4);
      const keyCount = dv.getUint32(i + 8, true);
      i += 12;
      const name = cstr(dv, i, end); i = name.next;
      const desc = cstr(dv, i, end); i = desc.next;
      if (i + 4 * keyCount > end) throw new Error(`bad key array at ${i}`);
      i += 4 * keyCount;
      const leaf = normComponent(name.text) + (ext ? "." + ext.toUpperCase() : "");
      const key = normPath([...parts, leaf].join("/"));
      if (!items.has(key)) {
        items.set(key, { id, pos: epos, size: esize, time: etime, ext, description: desc.text });
      }
    }
  }
  return { header, items, directoryBlocks };
}

// Native OpenAdditional() uses bOverwriteItems=FALSE: the first archive wins.
export function overlayIndexes(indexes) {
  const out = new Map();
  for (const index of indexes) {
    for (const [key, item] of index.items) {
      if (!out.has(key)) out.set(key, { ...item, archive: index.source ?? null });
    }
  }
  return out;
}

export function readItem(buffer, item, offset = 0, size = item.size) {
  if (offset > item.size) return new Uint8Array(0);
  const n = Math.min(size, item.size - offset);
  return new Uint8Array(buffer, item.pos + offset, n).slice();
}
