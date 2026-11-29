// Minimal PCX decoder for LithTech menu artwork.
//
// Nina's menu PCX files are version-5, 8-bpp RLE images with either three
// interleaved RGB planes (the menu artwork) or one 256-colour palette plane.
// Keeping this decoder outside a spike page lets a future lifted WASM guest and
// a plain WebGL2 page share the same pixel path.

const u16le = (u8, off) => u8[off] | (u8[off + 1] << 8);

function unpackRle(u8, expected) {
  const raw = new Uint8Array(expected);
  let p = 128;
  let n = 0;
  while (n < expected) {
    if (p >= u8.length) throw new Error("PCX: truncated image data");
    const b = u8[p++];
    if ((b & 0xc0) === 0xc0) {
      if (p >= u8.length) throw new Error("PCX: truncated RLE run");
      const count = b & 0x3f;
      const value = u8[p++];
      if (n + count > expected) throw new Error("PCX: RLE run overruns image");
      raw.fill(value, n, n + count);
      n += count;
    } else {
      raw[n++] = b;
    }
  }
  return raw;
}

export function decodePcx(u8) {
  if (!(u8 instanceof Uint8Array) || u8.length < 128) throw new Error("PCX: short header");
  if (u8[0] !== 0x0a) throw new Error(`PCX: bad manufacturer 0x${u8[0].toString(16)}`);
  if (u8[2] !== 1) throw new Error(`PCX: unsupported encoding ${u8[2]}`);
  if (u8[3] !== 8) throw new Error(`PCX: unsupported bpp ${u8[3]}`);

  const x0 = u16le(u8, 4);
  const y0 = u16le(u8, 6);
  const width = u16le(u8, 8) - x0 + 1;
  const height = u16le(u8, 10) - y0 + 1;
  const planes = u8[65];
  const bytesPerLine = u16le(u8, 66);
  if (!(width > 0 && height > 0) || bytesPerLine < width) {
    throw new Error(`PCX: bad geometry w=${width} h=${height} bpl=${bytesPerLine}`);
  }

  const raw = unpackRle(u8, bytesPerLine * planes * height);
  const rgba = new Uint8Array(width * height * 4);

  if (planes === 3) {
    // 24-bit PCX: each scanline stores all bytes of plane 0, then plane 1,
    // then plane 2. Pillow's PCX plugin uses the same row-major layout.
    for (let y = 0; y < height; y++) {
      for (let x = 0; x < width; x++) {
        const o = (y * width + x) * 4;
        for (let c = 0; c < 3; c++) {
          rgba[o + c] = raw[(y * planes + c) * bytesPerLine + x];
        }
        rgba[o + 3] = 255;
      }
    }
    return { width, height, rgba };
  }

  if (planes === 1) {
    const marker = u8.length - 769;
    if (marker < 128 || u8[marker] !== 0x0c) throw new Error("PCX: missing 256-colour palette");
    const palette = u8.subarray(marker + 1, marker + 769);
    for (let y = 0; y < height; y++) {
      for (let x = 0; x < width; x++) {
        const idx = raw[y * bytesPerLine + x] * 3;
        const o = (y * width + x) * 4;
        rgba[o] = palette[idx];
        rgba[o + 1] = palette[idx + 1];
        rgba[o + 2] = palette[idx + 2];
        rgba[o + 3] = 255;
      }
    }
    return { width, height, rgba };
  }

  throw new Error(`PCX: unsupported plane count ${planes}`);
}
