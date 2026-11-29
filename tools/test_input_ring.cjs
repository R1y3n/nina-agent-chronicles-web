// Browser-free test for the SharedArrayBuffer input ring used by the Nina
// worker shell.  Run with `node tools/test_input_ring.cjs`.
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const vm = require("node:vm");

const root = path.resolve(__dirname, "..");
const source = fs.readFileSync(path.join(root, "app", "input_ring.js"), "utf8");
const sandbox = { SharedArrayBuffer, Atomics, Int32Array, console };
sandbox.globalThis = sandbox;
vm.runInNewContext(source, sandbox, { filename: "input_ring.js" });
const R = sandbox.NinaInputRing;

assert.ok(R, "input_ring.js did not install NinaInputRing");
assert.equal(R.CAP, 256);

const ring = R.create();
assert.ok(ring, "SharedArrayBuffer ring creation failed");
// Stats objects come from the vm realm, so compare their JSON form.
assert.equal(JSON.stringify(R.stats(ring)), JSON.stringify({ pushed: 0, consumed: 0, dropped: 0 }));

// Fill past capacity: the oldest events stay queued and the excess is counted.
for (let i = 0; i < 256; i++) assert.equal(R.push(ring, [1, i, i + 1, 0, 0]), true);
for (let i = 256; i < 300; i++) assert.equal(R.push(ring, [1, i, i + 1, 0, 0]), false);
let s = R.stats(ring);
assert.equal(s.pushed, 300);
assert.equal(s.dropped, 44);

for (let i = 0; i < 256; i++) {
  assert.deepEqual(Array.from(R.pop(ring)), [1, i, i + 1, 0, 0], "FIFO order broke at " + i);
}
s = R.stats(ring);
assert.equal(s.consumed, 256);
assert.equal(R.pop(ring), null); // the 44 pushes past capacity were dropped

// Push after both indices have reached 256: the ring wraps to slot 0.
for (let i = 300; i < 305; i++) assert.equal(R.push(ring, [5, i, 1, 0, 0]), true);
for (let i = 300; i < 305; i++) {
  assert.deepEqual(Array.from(R.pop(ring)), [5, i, 1, 0, 0], "wrapped FIFO order broke at " + i);
}
assert.equal(R.pop(ring), null);
s = R.stats(ring);
assert.equal(s.pushed, 305);
assert.equal(s.consumed, 261);
assert.equal(s.dropped, 44);

assert.equal(R.attach(null), null);
assert.equal(R.attach(new SharedArrayBuffer(4)), null);

console.log("INPUT_RING_OK");
