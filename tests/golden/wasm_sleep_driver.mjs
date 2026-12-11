// v2.9.0 (E4.4, Studio NOX-003): `wasm32-freestanding --asyncify` — `nox.time.sleep_ms` host zamanlayıcısıyla programı host'a askıya alır. Host'un `sleepMs`i
// HİÇ beklemez (tarayıcının ana iş parçacığı gibi); yine de uyku süresi geçer ve JS olay döngüsü uyku boyunca çalışır. `process` yeteneği verilmez.
// Kullanım: node wasm_sleep_driver.mjs <wasm_host.mjs> <prog.wasm>
import fs from 'node:fs';
import path from 'node:path';
import { pathToFileURL } from 'node:url';

const [hostPath, wasmPath] = process.argv.slice(2);
const { runNox } = await import(pathToFileURL(path.resolve(hostPath)).href);
let ticks = 0;
const iv = setInterval(() => ticks++, 5);
const t0 = performance.now();
const code = await runNox(fs.readFileSync(wasmPath), {
  write: (fd, b) => { process.stdout.write(Buffer.from(b)); return b.length; },
  read: () => 0,
  clockMs: (k) => (k === 0 ? Date.now() : performance.now()),
  randomFill: (b) => b,
  sleepMs: () => {},
});
clearInterval(iv);
const ms = performance.now() - t0;
console.log('exit', code, 'slept', ms >= 240, 'event loop ran', ticks >= 10);
