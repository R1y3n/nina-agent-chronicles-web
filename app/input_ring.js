// Shared-memory input queue for the synchronous Nina worker.
//
// A no-Asyncify WASM runtime never returns to the worker's event loop, so
// postMessage() events sit undelivered no matter how many frames the guest
// renders.  The page writes directly into this ring instead; web_next_event()
// reads it synchronously from inside WASM.  SharedArrayBuffer requires the
// COOP/COEP headers added to tools/serve_assets.py.
(function (global) {
  "use strict";

  const CAP = 256;
  const CTRL_WORDS = 8;
  const DATA_WORDS = CAP * 5;
  // ctrl: 0 head, 1 tail, 2 dropped, 3 pushed, 4 consumed, 5..7 reserved
  const HEAD = 0, TAIL = 1, DROPPED = 2, PUSHED = 3, CONSUMED = 4;

  function attach(sab) {
    if (!sab || typeof Atomics === "undefined" || !Atomics.load) return null;
    if (sab.byteLength < (CTRL_WORDS + DATA_WORDS) * 4) return null;
    return {
      sab,
      cap: CAP,
      ctrl: new Int32Array(sab, 0, CTRL_WORDS),
      data: new Int32Array(sab, CTRL_WORDS * 4, DATA_WORDS),
    };
  }

  function create() {
    try {
      if (typeof SharedArrayBuffer === "undefined" || typeof Atomics === "undefined" ||
          !Atomics.load || !Atomics.store) return null;
      const sab = new SharedArrayBuffer((CTRL_WORDS + DATA_WORDS) * 4);
      const ring = attach(sab);
      if (!ring) return null;
      Atomics.store(ring.ctrl, HEAD, 0);
      Atomics.store(ring.ctrl, TAIL, 0);
      Atomics.store(ring.ctrl, DROPPED, 0);
      Atomics.store(ring.ctrl, PUSHED, 0);
      Atomics.store(ring.ctrl, CONSUMED, 0);
      return ring;
    } catch (e) {
      // Without cross-origin isolation SharedArrayBuffer is unavailable.
      return null;
    }
  }

  function push(ring, ev) {
    if (!ring) return false;
    const head = Atomics.load(ring.ctrl, HEAD);
    const tail = Atomics.load(ring.ctrl, TAIL);
    Atomics.add(ring.ctrl, PUSHED, 1);
    if (tail - head >= ring.cap) {
      Atomics.add(ring.ctrl, DROPPED, 1);
      return false;
    }
    const base = (tail % ring.cap) * 5;
    for (let i = 0; i < 5; i++) ring.data[base + i] = (ev[i] | 0);
    // Release: the data writes above are visible once tail is published.
    Atomics.store(ring.ctrl, TAIL, tail + 1);
    return true;
  }

  function pop(ring) {
    if (!ring) return null;
    const head = Atomics.load(ring.ctrl, HEAD);
    const tail = Atomics.load(ring.ctrl, TAIL); // acquire
    if (head >= tail) return null;
    const base = (head % ring.cap) * 5;
    const ev = [
      ring.data[base], ring.data[base + 1], ring.data[base + 2],
      ring.data[base + 3], ring.data[base + 4],
    ];
    Atomics.store(ring.ctrl, HEAD, head + 1);
    Atomics.add(ring.ctrl, CONSUMED, 1);
    return ev;
  }

  function stats(ring) {
    if (!ring) return { pushed: 0, consumed: 0, dropped: 0 };
    return {
      pushed: Atomics.load(ring.ctrl, PUSHED),
      consumed: Atomics.load(ring.ctrl, CONSUMED),
      dropped: Atomics.load(ring.ctrl, DROPPED),
    };
  }

  global.NinaInputRing = { CAP, create, attach, push, pop, stats };
})(typeof globalThis !== "undefined" ? globalThis : this);
