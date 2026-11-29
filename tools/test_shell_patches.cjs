// Fast, browser-free check that the generated worker shell still contains the
// patch-only input/timing/layout fixes.  Run after build_engine_shell.sh.
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const vm = require("node:vm");

const root = path.resolve(__dirname, "..");
const read = p => fs.readFileSync(path.join(root, p), "utf8");

const html = read("spikes/uewasm/out_engine_v3/web/index.html");
const glue = read("spikes/uewasm/out_engine_v3/web/game.js");
const worker = read("app/nina_worker.js");

const expect = (text, needle, label) =>
  assert.ok(text.includes(needle), label + ": missing " + JSON.stringify(needle));

expect(html, 'const wasmUrl = new URL("game.wasm.gz?v=" + stamp, location.href).href;',
  "index.html single gzip WASM URL");
expect(html, 'wasmUrl,', "index.html hands WASM URL to worker");
expect(html, 'input_ring.js?v=', "index.html input ring script");
expect(html, 'NinaInputRing.create()', "index.html ring creation");
expect(html, 'inputSab: inputRing ? inputRing.sab : null', "index.html ring handoff");
expect(html, 'shared ring active', "index.html ring diagnostic");
expect(html, 'audio_ring.js?v=', "index.html audio ring script");
expect(html, 'NinaAudioRing.create()', "index.html audio ring creation");
expect(html, 'audioSab: audioRing ? audioRing.sab : null', "index.html audio ring handoff");
expect(html, 'ninaAudioUnlock', "index.html audio unlock on user gesture");
expect(html, 'const audioRingSource = "', "index.html inlines the audio ring helper");
expect(html, 'registerProcessor("nina-audio-out"', "index.html page-side AudioWorklet");
const workletCode = html.slice(html.indexOf("const audioWorkletCode"), html.indexOf("let ninaAudio"));
assert.ok(!workletCode.includes("importScripts"), "index.html worklet must not call importScripts");

// A syntax error inside the inlined helper would only appear at runtime in the
// AudioWorkletGlobalScope.  Parse both the host script and the generated
// worklet module here so the browser check starts from known-good JavaScript.
for (const m of html.matchAll(/<script\b[^>]*>([\s\S]*?)<\/script>/gi)) {
  if (m[1].trim()) new vm.Script(m[1], { filename: "index.html" });
}
const ringLiteral = html.match(/const audioRingSource = ("(?:\\.|[^"\\])*");/);
assert.ok(ringLiteral, "index.html audio ring source is a JSON string literal");
const ringSource = JSON.parse(ringLiteral[1]);
new vm.Script(ringSource, { filename: "audio_ring.js" });
const workletPrefix = "const audioWorkletCode = audioRingSource + `";
const workletStart = html.indexOf(workletPrefix);
const workletEnd = html.indexOf("`;", workletStart);
assert.ok(workletStart >= 0 && workletEnd > workletStart, "index.html worklet template found");
new vm.Script(ringSource + html.slice(workletStart + workletPrefix.length, workletEnd),
  { filename: "nina-audio-out.js" });

expect(html, 'audio: worklet ready', "index.html audio diagnostic");
expect(html, '!document.getElementById("nina-diag")', "index.html single diag element");
expect(html, 'new URL("Nina%20Agent%20Chronicles/NINA.REZ", ninaWorkerRezRoot).toString()',
  "index.html same-origin REZ default");
expect(html, 'width:100vw;height:100vh;', "index.html full-viewport canvas");
expect(html, 'ctx.drawImage(m.bitmap, offX, offY,', "index.html letterboxed blit");
expect(html, 'send([8, 1, 0, 0, 0])', "index.html focus event");

expect(glue, 'NinaInputRing.pop(Module.uewInputRing)', "game.js ring consume");
expect(glue, 'NinaAudioRing.write(A.ring, src, count)', "game.js PCM ring producer");
expect(glue, 'NinaAudioRing.queued(A.ring)', "game.js PCM ring queue");
expect(glue, '((typeof Module !== "undefined" && Module.canvas) ||',
  "game.js worker-safe canvas probes");
assert.ok(!glue.includes('document.getElementById("canvas")) ? 1 : 0'),
  "game.js still has the headless canvas probe");
expect(glue, 'ninaWait(33 - (now - ninaLastFrame))', "game.js present pacing");
expect(glue, 'const end = performance.now() + ms', "game.js real-time Sleep");

expect(worker, 'openSingleWasm(m, report)', "worker prefers single gzip WASM response");
expect(worker, 'openPartStream(m, report)', "worker keeps part fallback");
expect(worker, 'if (m.inputRingUrl) importScripts(m.inputRingUrl)', "worker ring import");
expect(worker, 'if (m.audioRingUrl) importScripts(m.audioRingUrl)', "worker audio ring import");
expect(worker, 'NinaInputRing.attach(m.inputSab)', "worker ring attach");
expect(worker, 'NinaAudioRing.attach(m.audioSab)', "worker audio ring attach");
expect(worker, 'pushInput([8, 1, 0, 0, 0])', "worker focus push");

console.log("SHELL_PATCHES_OK");
