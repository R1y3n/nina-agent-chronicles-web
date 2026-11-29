mergeInto(LibraryManager.library, {
  // JS-side VFS seam. The host installs archive byte arrays into
  // globalThis.__NINA_REZ_ARCHIVES before calling into WASM.
  rez_read_raw: function(archiveId, filePos, itemOffset, size, dstPtr) {
    const archives = globalThis.__NINA_REZ_ARCHIVES || [];
    const bytes = archives[archiveId >>> 0];
    if (!bytes || !(bytes instanceof Uint8Array)) return 0;

    const abs = (filePos >>> 0) + (itemOffset >>> 0);
    if (abs > bytes.length) return 0;
    const n = Math.min(size >>> 0, bytes.length - abs);
    if (n === 0) return 0;

    HEAPU8.set(bytes.subarray(abs, abs + n), dstPtr >>> 0);
    return n;
  }
});
