// v2.9.0 (E4.4): `--reactor` modülü — `_initialize` bir kez, durum korunur, skaler + UTF-8 `str` ABI'si, istisna -> `NoxError`, ham ABI (`nox_reactor_*`).
// Kullanım: node wasm_reactor_driver.mjs <wasm_host.mjs> <prog.wasm>
import fs from 'node:fs';
import path from 'node:path';
import { pathToFileURL } from 'node:url';

const [hostPath, wasmPath] = process.argv.slice(2);
const { loadNoxReactor, createHost, NoxError } = await import(pathToFileURL(path.resolve(hostPath)).href);
const bytes = fs.readFileSync(wasmPath);

// Ham ABI: `_initialize`dan önce çağrı hata kaydeder.
{
  const host = createHost({ write: (fd, b) => b.length, read: () => 0, clockMs: () => 0, randomFill: (b) => b, sleepMs: () => {} });
  const { instance } = await WebAssembly.instantiate(bytes, host.imports);
  host.bind(instance);
  const x = instance.exports;
  const r = x.add(1n, 2n);
  const p = x.nox_reactor_error();
  const n = new DataView(x.memory.buffer).getUint32(p, true);
  console.log('raw before init:', r, new TextDecoder().decode(new Uint8Array(x.memory.buffer, p + 4, n)));
  x.nox_reactor_free(p);
  console.log('raw error cleared:', x.nox_reactor_error());
}

const out = [];
const nox = await loadNoxReactor(bytes, { write: (fd, b) => { out.push(new TextDecoder().decode(b)); return b.length; }, read: () => 0, clockMs: () => 0, randomFill: (b) => b, sleepMs: () => {} });
console.log('init output:', JSON.stringify(out.join('')));
const add = nox.bind('add', ['int', 'int'], 'int');
const bump = nox.bind('bump', [], 'int');
const greet = nox.bind('greet', ['str', 'bool'], 'str');
const seen = nox.bind('seen', [], 'int');
const half = nox.bind('half', ['float'], 'float');
const check = nox.bind('check', ['int']);
const isEven = nox.bind('is_even', ['int'], 'bool');
console.log('add', add(40, 2n), add(-5, 3));
console.log('bump', bump(), bump(), bump());
console.log('greet', greet('Dünya 🌙', true), greet('', false));
console.log('seen', seen());
console.log('half', half(5), 'even', isEven(4), isEven(7));
check(1);
try {
  check(-3);
} catch (e) {
  console.log('error', e instanceof NoxError, e.name, e.message);
}
console.log('after error bump', bump());
const x = nox.exports;
const bad = x.nox_reactor_alloc(2);
new Uint8Array(x.memory.buffer, bad, 2).set([0xff, 0xfe]);
console.log('bad utf8', x.greet(bad, 2, 1), new NoxError('x: y').name);
const ep = x.nox_reactor_error();
console.log('bad utf8 error', ep !== 0);
x.nox_reactor_free(ep);
x.nox_reactor_free(bad);
const before = x.memory.buffer.byteLength;
for (let i = 0; i < 20000; i++) greet('x'.repeat(i % 64), i % 2 === 0) && seen();
const grew = x.memory.buffer.byteLength - before;
for (let i = 0; i < 20000; i++) { try { check(-1); } catch {} }
console.log('loop ok', seen(), 'error loop stable', x.memory.buffer.byteLength - before === grew);
