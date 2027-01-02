// Runs tests/wasm/exports.zn: functions JavaScript provides, and pub fns called after main.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { WASI } from 'node:wasi';

const module = new WebAssembly.Module(readFileSync(process.argv[2]));
const names = WebAssembly.Module.exports(module).map(item => item.name);
assert.deepEqual(names, ['memory', 'malloc', '_start', 'tick', 'half', 'greeting', 'length']);
assert.equal(WebAssembly.Module.customSections(module, 'zinc.no-input').length, 1);

const logged = [];
let output = '';
const wasi = new WASI({ version: 'preview1', returnOnExit: true });
const text = pointer => {
  const bytes = new Uint8Array(exports.memory.buffer);
  return new TextDecoder().decode(bytes.slice(pointer, bytes.indexOf(0, pointer)));
};
const { exports } = await WebAssembly.instantiate(module, {
  wasi_snapshot_preview1: {
    ...wasi.wasiImport,
    fd_write(fd, vectors, count, written) {
      const view = new DataView(exports.memory.buffer);
      let total = 0;
      for (let i = 0; i < count; i++) {
        const start = view.getUint32(vectors + i * 8, true), size = view.getUint32(vectors + i * 8 + 4, true);
        output += new TextDecoder().decode(new Uint8Array(exports.memory.buffer, start, size));
        total += size;
      }
      view.setUint32(written, total, true);
      return 0;
    },
  },
  env: { js_add: (a, b) => a + b, js_double: value => value * 2n, js_log: pointer => { logged.push(text(pointer)); } },
});
assert.equal(wasi.start({ exports }), 0);
assert.equal(output, '2.5 -42\n');
assert.deepEqual(logged, ['text from main']);
// main has returned, but its globals are kept and printing still works.
output = '';
assert.equal(exports.tick(1.5), 1);
assert.equal(exports.tick(2.5), 2);
assert.equal(output, 'tick 1 at 1.5\ntick 2 at 2.5\n');
assert.equal(exports.half(5), 2.5);
assert.equal(text(exports.greeting()), 'hello from Zinc');
const input = new TextEncoder().encode('Zinc\0'), pointer = exports.malloc(input.length);
new Uint8Array(exports.memory.buffer, pointer).set(input);
assert.equal(exports.length(pointer), 4);
console.log('Wasm host functions and exports: passed');
