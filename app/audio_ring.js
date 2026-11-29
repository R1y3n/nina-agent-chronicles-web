// Shared-memory PCM queue for the synchronous Nina worker.
//
// The worker never returns to its event loop while WASM runs, so an
// AudioWorklet inside the worker can never finish its async addModule() or
// receive port messages.  Instead the guest mixer writes interleaved float
// frames into this ring and the page's AudioContext drains it in real time.
// SharedArrayBuffer requires the COOP/COEP headers in tools/serve_assets.py.
(function (global) {
  "use strict";

  const CTRL_WORDS = 8;
  // ctrl: 0 head (producer frame count), 1 tail (consumer frame count),
  //       2 dropped frames, 3 successful write calls, 4..7 reserved
  const HEAD = 0, TAIL = 1, DROPPED = 2, WRITES = 3;
  const DEFAULT_FRAMES = 8192; // ~186 ms at 44.1 kHz

  function create(frames) {
    if (typeof SharedArrayBuffer === "undefined" || typeof Atomics === "undefined") return null;
    frames = Math.max(2, Math.floor(Number(frames) || DEFAULT_FRAMES));
    let cap = 1;
    while (cap < frames) cap *= 2;
    const sab = new SharedArrayBuffer(CTRL_WORDS * 4 + cap * 2 * 4);
    return attach(sab);
  }

  function attach(sab) {
    if (!sab || typeof Atomics === "undefined" || !Atomics.load) return null;
    const reserved = CTRL_WORDS * 4;
    if (sab.byteLength <= reserved + 8) return null;
    const ctrl = new Int32Array(sab, 0, CTRL_WORDS);
    let frames = Math.floor((sab.byteLength - reserved) / 8);
    let cap = 1;
    while (cap * 2 <= frames) cap *= 2;
    if (cap < 2) return null;
    return {
      sab,
      cap,
      mask: cap - 1,
      ctrl,
      data: new Float32Array(sab, reserved, cap * 2),
    };
  }

  // src is an interleaved Float32Array: [L0, R0, L1, R1, ...].
  function write(ring, src, count) {
    if (!ring || !src || !(count > 0)) return 0;
    const cap = ring.cap;
    const head = Atomics.load(ring.ctrl, HEAD);
    const tail = Atomics.load(ring.ctrl, TAIL);
    const used = head - tail;
    const n = count < cap - used ? count : cap - used;
    if (n <= 0) {
      Atomics.add(ring.ctrl, DROPPED, count);
      return 0;
    }
    const start = head & ring.mask;
    const first = Math.min(n, cap - start);
    ring.data.set(src.subarray(0, first * 2), start * 2);
    if (n > first) ring.data.set(src.subarray(first * 2, n * 2), 0);
    // Release the samples only after both (possibly wrapped) writes landed.
    Atomics.store(ring.ctrl, HEAD, head + n);
    Atomics.add(ring.ctrl, WRITES, 1);
    if (n < count) Atomics.add(ring.ctrl, DROPPED, count - n);
    return n;
  }

  // out is an interleaved Float32Array; frames with no PCM are zeroed.
  function read(ring, out, frames) {
    if (!ring || !out || !(frames > 0)) return 0;
    frames = Math.min(frames, out.length >> 1);
    const head = Atomics.load(ring.ctrl, HEAD);
    const tail = Atomics.load(ring.ctrl, TAIL);
    const n = Math.min(frames, head - tail);
    if (n <= 0) {
      out.fill(0, 0, frames * 2);
      return 0;
    }
    const start = tail & ring.mask;
    const first = Math.min(n, cap_start(ring, start));
    out.set(ring.data.subarray(start * 2, (start + first) * 2), 0);
    if (n > first) out.set(ring.data.subarray(0, (n - first) * 2), first * 2);
    if (n < frames) out.fill(0, n * 2, frames * 2);
    // Consume only after the copy, so the producer cannot reuse the slots yet.
    Atomics.store(ring.ctrl, TAIL, tail + n);
    return n;
  }

  function cap_start(ring, start) {
    return ring.cap - start;
  }

  function queued(ring) {
    if (!ring) return 0;
    const n = Atomics.load(ring.ctrl, HEAD) - Atomics.load(ring.ctrl, TAIL);
    return n > 0 ? n : 0;
  }

  function stats(ring) {
    if (!ring) return { cap: 0, queued: 0, dropped: 0, writes: 0 };
    return {
      cap: ring.cap,
      queued: queued(ring),
      dropped: Atomics.load(ring.ctrl, DROPPED),
      writes: Atomics.load(ring.ctrl, WRITES),
    };
  }

  // Fast-forward drops stale output; keep the drop counter for diagnostics.
  function reset(ring) {
    if (!ring) return;
    Atomics.store(ring.ctrl, HEAD, 0);
    Atomics.store(ring.ctrl, TAIL, 0);
  }

  global.NinaAudioRing = {
    create,
    attach,
    write,
    read,
    queued,
    stats,
    reset,
    DEFAULT_FRAMES,
    CTRL_WORDS,
  };
})(globalThis);
