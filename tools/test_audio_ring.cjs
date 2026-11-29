// Browser-free check for the shared PCM queue used by the worker/page audio
// split.  SharedArrayBuffer and Atomics are available in Node without a browser.
const assert = require("node:assert/strict");

require("../app/audio_ring.js");
const R = globalThis.NinaAudioRing;
assert.ok(R && typeof R.create === "function", "audio_ring.js did not install NinaAudioRing");

const ring = R.create(16);
assert.ok(ring && ring.cap === 16, "expected a 16-frame ring");

function ramp(count, base) {
  const a = new Float32Array(count * 2);
  for (let i = 0; i < count; i++) {
    a[i * 2] = base + i;
    a[i * 2 + 1] = -(base + i);
  }
  return a;
}

const first = ramp(10, 1);
assert.equal(R.write(ring, first, 10), 10);
assert.equal(R.queued(ring), 10);
assert.deepEqual(R.stats(ring), { cap: 16, queued: 10, dropped: 0, writes: 1 });

const out = new Float32Array(12 * 2).fill(NaN);
assert.equal(R.read(ring, out, 12), 10);
for (let i = 0; i < 10; i++) {
  assert.equal(out[i * 2], first[i * 2]);
  assert.equal(out[i * 2 + 1], first[i * 2 + 1]);
}
assert.equal(out[20], 0, "underrun left channel must be silent");
assert.equal(out[21], 0, "underrun right channel must be silent");
assert.equal(R.queued(ring), 0);

// Cross the physical end of the buffer; logical frame order must be preserved.
const wrapped = ramp(12, 100);
assert.equal(R.write(ring, wrapped, 12), 12);
const wrapOut = new Float32Array(12 * 2).fill(NaN);
assert.equal(R.read(ring, wrapOut, 12), 12);
for (let i = 0; i < 12; i++) {
  assert.equal(wrapOut[i * 2], wrapped[i * 2]);
  assert.equal(wrapOut[i * 2 + 1], wrapped[i * 2 + 1]);
}

// Overflow drops whole write blocks instead of overwriting unread samples.
const tooMuch = ramp(20, 1000);
assert.equal(R.write(ring, tooMuch, 20), 16);
let s = R.stats(ring);
assert.equal(s.queued, 16);
assert.equal(s.dropped, 4);
assert.equal(s.writes, 3);
const full = new Float32Array(16 * 2);
assert.equal(R.read(ring, full, 16), 16);
for (let i = 0; i < 16; i++) {
  assert.equal(full[i * 2], tooMuch[i * 2]);
  assert.equal(full[i * 2 + 1], tooMuch[i * 2 + 1]);
}

// Fast-forward resets remove stale PCM but keep diagnostics.
R.write(ring, ramp(8, 2000), 8);
R.reset(ring);
assert.equal(R.queued(ring), 0);
assert.equal(R.stats(ring).dropped, 4);

console.log("AUDIO_RING_OK");
