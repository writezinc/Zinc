#!/bin/sh
# Compile the Zinc compiler to WebAssembly with its own backend, then let that compiler
# compile itself under Node. Both modules must be identical.
set -eu
ROOT=$(cd "$(dirname "$0")/.." && pwd)
cd "$ROOT"
OUT=build/wasm-selfhost
mkdir -p "$OUT"
sed 's/^[[:space:]]*//; s/[[:space:]]*$//; /^#/d; /^$/d' compiler/sources.list | while IFS= read -r file; do
  cat "$file"; echo
done > "$OUT/compiler.zn"
cat > "$OUT/run.mjs" <<'JS'
import { readFileSync } from 'node:fs';
import { WASI } from 'node:wasi';
const env = Object.fromEntries(Object.entries(process.env).filter(([name]) => name.startsWith('ZINC_')));
const wasi = new WASI({ version: 'preview1', args: process.argv.slice(2), env, returnOnExit: true, preopens: { '.': process.cwd() } });
// Only WASI is provided: any other import makes this fail.
const { instance } = await WebAssembly.instantiate(readFileSync(process.argv[2]), { wasi_snapshot_preview1: wasi.wasiImport });
process.exitCode = wasi.start(instance);
JS
export ZINC_BACKEND=wasm ZINC_WASM_MEMORY_MB=1024 ZINC_WASM_STACK_KB=8192
export ZINC_WASM_RUNTIME="${ZINC_WASM_RUNTIME:-build/zinc-runtime.wasm}"
bin/zincc "$OUT/compiler.zn" "$OUT/stage1.wasm"
# Node 22 can crash when its WASI allocates memory during a fast call from Wasm, because
# that may start a garbage collection. Turn those calls off.
node --no-warnings --no-turbo-fast-api-calls "$OUT/run.mjs" "$OUT/stage1.wasm" "$OUT/compiler.zn" "$OUT/stage2.wasm"
cmp "$OUT/stage1.wasm" "$OUT/stage2.wasm"
echo "Wasm self-hosting: stage 1 and stage 2 are identical ($(wc -c < "$OUT/stage1.wasm") bytes)"
