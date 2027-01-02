import { closeSync, openSync } from 'node:fs';
import { readFile } from 'node:fs/promises';
import { dirname, resolve } from 'node:path';
import { WASI } from 'node:wasi';

const modulePath = process.argv[2];
const inputPath = process.argv[3];
if (!modulePath) {
  console.error('usage: node run_wasi.mjs module.wasm [stdin-file|-] [program-args...]');
  process.exit(2);
}

const hasInputFile = inputPath && inputPath !== '-';
const stdin = hasInputFile ? openSync(inputPath, 'r') : 0;
const env = process.env.ZINC_WASI_TEST_ENV === undefined
  ? {}
  : { ZINC_WASI_TEST: process.env.ZINC_WASI_TEST_ENV };
const wasi = new WASI({
  version: 'preview1',
  args: [modulePath, ...process.argv.slice(4)],
  env,
  stdin,
  preopens: { '/sandbox': dirname(resolve(modulePath)) },
});
const bytes = await readFile(modulePath);
const { instance } = await WebAssembly.instantiate(bytes, {
  wasi_snapshot_preview1: wasi.wasiImport,
});
const exitCode = wasi.start(instance);
if (hasInputFile) closeSync(stdin);
if (exitCode !== 0) {
  console.error(`WASI program exited with ${exitCode}, expected 0`);
  process.exitCode = 1;
} else {
  console.error('WASI execution: passed');
}
