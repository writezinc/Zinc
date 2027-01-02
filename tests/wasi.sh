#!/bin/sh
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
BUILD=${BUILD:-"$ROOT/build/wasi"}
NODE=${NODE:-node}
ZINC=${ZINC:-"$ROOT/bin/zinc"}

if [ -z "${WASI_CLANG:-}" ] && [ -z "${WASI_SDK_PATH:-}" ]; then
  echo 'set WASI_SDK_PATH or WASI_CLANG to a WASI SDK' >&2
  exit 2
fi

mkdir -p "$BUILD"
"$ZINC" "$ROOT/tests/wasm/integer_control_flow.zn" \
  --wasi -O2 -o "$BUILD/integer-control-flow.wasm"

MAGIC=$(od -An -tx1 -N4 "$BUILD/integer-control-flow.wasm" | tr -d ' \n')
if [ "$MAGIC" != "0061736d" ]; then
  echo "expected WebAssembly module magic 0061736d, got $MAGIC" >&2
  exit 1
fi

"$NODE" "$ROOT/tests/wasm/run_wasi.mjs" "$BUILD/integer-control-flow.wasm"

"$ZINC" "$ROOT/tests/wasm/string_print.zn" \
  --wasi -O2 -o "$BUILD/string-print.wasm"
"$NODE" "$ROOT/tests/wasm/run_wasi.mjs" "$BUILD/string-print.wasm" \
  >"$BUILD/string-print.actual"
printf 'WASI preview: 42\n' >"$BUILD/string-print.expected"
if ! cmp -s "$BUILD/string-print.expected" "$BUILD/string-print.actual"; then
  echo 'WASI string/print output did not match expected text' >&2
  diff -u "$BUILD/string-print.expected" "$BUILD/string-print.actual" >&2 || true
  exit 1
fi
echo 'WASI string/print output: passed'

"$ZINC" "$ROOT/tests/wasm/filesystem.zn" \
  --wasi -O2 -o "$BUILD/filesystem.wasm"
"$NODE" "$ROOT/tests/wasm/run_wasi.mjs" "$BUILD/filesystem.wasm" \
  >"$BUILD/filesystem.actual"
printf 'WASI file: from WASI\n' >"$BUILD/filesystem.expected"
if ! cmp -s "$BUILD/filesystem.expected" "$BUILD/filesystem.actual"; then
  echo 'WASI filesystem round-trip output did not match expected text' >&2
  diff -u "$BUILD/filesystem.expected" "$BUILD/filesystem.actual" >&2 || true
  exit 1
fi
echo 'WASI preopened filesystem text round-trip: passed'

"$ZINC" "$ROOT/tests/wasm/binary_filesystem.zn" \
  --wasi -O2 -o "$BUILD/binary-filesystem.wasm"
"$NODE" "$ROOT/tests/wasm/run_wasi.mjs" "$BUILD/binary-filesystem.wasm" \
  >"$BUILD/binary-filesystem.actual"
printf 'WASI binary file: passed\n' >"$BUILD/binary-filesystem.expected"
if ! cmp -s "$BUILD/binary-filesystem.expected" "$BUILD/binary-filesystem.actual"; then
  echo 'WASI binary filesystem round-trip did not match expected output' >&2
  diff -u "$BUILD/binary-filesystem.expected" "$BUILD/binary-filesystem.actual" >&2 || true
  exit 1
fi
echo 'WASI binary filesystem round-trip: passed'

printf 'hello from stdin\n' >"$BUILD/stdin.txt"
"$ZINC" "$ROOT/tests/wasm/stdin.zn" \
  --wasi -O2 -o "$BUILD/stdin.wasm"
"$NODE" "$ROOT/tests/wasm/run_wasi.mjs" "$BUILD/stdin.wasm" "$BUILD/stdin.txt" \
  >"$BUILD/stdin.actual"
printf 'WASI input: hello from stdin\n' >"$BUILD/stdin.expected"
if ! cmp -s "$BUILD/stdin.expected" "$BUILD/stdin.actual"; then
  echo 'WASI stdin output did not match expected text' >&2
  diff -u "$BUILD/stdin.expected" "$BUILD/stdin.actual" >&2 || true
  exit 1
fi
echo 'WASI stdin line input: passed'

awk 'BEGIN { printf "\n"; for (i = 0; i < 5000; i++) printf "x"; printf "\n" }' \
  >"$BUILD/stdin-edges.txt"
"$ZINC" "$ROOT/tests/wasm/stdin_edges.zn" \
  --wasi -O2 -o "$BUILD/stdin-edges.wasm"
"$NODE" "$ROOT/tests/wasm/run_wasi.mjs" "$BUILD/stdin-edges.wasm" \
  "$BUILD/stdin-edges.txt" >"$BUILD/stdin-edges.actual"
printf 'WASI stdin edge cases: passed\n' >"$BUILD/stdin-edges.expected"
if ! cmp -s "$BUILD/stdin-edges.expected" "$BUILD/stdin-edges.actual"; then
  echo 'WASI stdin edge-case output did not match expected text' >&2
  diff -u "$BUILD/stdin-edges.expected" "$BUILD/stdin-edges.actual" >&2 || true
  exit 1
fi
echo 'WASI stdin blank/long/EOF cases: passed'

"$ZINC" "$ROOT/tests/wasm/float_control_flow.zn" \
  --wasi -O2 -o "$BUILD/float-control-flow.wasm"
"$NODE" "$ROOT/tests/wasm/run_wasi.mjs" "$BUILD/float-control-flow.wasm" \
  >"$BUILD/float-control-flow.actual"
printf 'WASI float: 5 2 -0.875\n' >"$BUILD/float-control-flow.expected"
if ! cmp -s "$BUILD/float-control-flow.expected" "$BUILD/float-control-flow.actual"; then
  echo 'WASI floating-point output did not match expected text' >&2
  diff -u "$BUILD/float-control-flow.expected" "$BUILD/float-control-flow.actual" >&2 || true
  exit 1
fi
echo 'WASI floating-point control flow: passed'

"$ZINC" "$ROOT/tests/wasm/environment.zn" \
  --wasi -O2 -o "$BUILD/environment.wasm"
ZINC_WASI_TEST_ENV=wasi-env-ok "$NODE" "$ROOT/tests/wasm/run_wasi.mjs" \
  "$BUILD/environment.wasm" >"$BUILD/environment.actual"
printf 'WASI environment: wasi-env-ok\n' >"$BUILD/environment.expected"
if ! cmp -s "$BUILD/environment.expected" "$BUILD/environment.actual"; then
  echo 'WASI environment output did not match expected text' >&2
  diff -u "$BUILD/environment.expected" "$BUILD/environment.actual" >&2 || true
  exit 1
fi
echo 'WASI environment variable: passed'

"$ZINC" "$ROOT/tests/wasm/runtime_helpers.zn" \
  --wasi -O2 -o "$BUILD/runtime-helpers.wasm"
"$NODE" "$ROOT/tests/wasm/run_wasi.mjs" "$BUILD/runtime-helpers.wasm" \
  >"$BUILD/runtime-helpers.actual"
printf 'WASI runtime helpers: passed\n' >"$BUILD/runtime-helpers.expected"
if ! cmp -s "$BUILD/runtime-helpers.expected" "$BUILD/runtime-helpers.actual"; then
  echo 'WASI string/bytes helper output did not match expected text' >&2
  diff -u "$BUILD/runtime-helpers.expected" "$BUILD/runtime-helpers.actual" >&2 || true
  exit 1
fi
echo 'WASI string/bytes runtime helpers: passed'

for opt in -O0 -O3; do
  level=${opt#-}
  "$ZINC" "$ROOT/tests/wasm/float_control_flow.zn" \
    --wasi "$opt" -o "$BUILD/float-$level.wasm"
  "$NODE" "$ROOT/tests/wasm/run_wasi.mjs" "$BUILD/float-$level.wasm" \
    >"$BUILD/float-$level.actual"
  printf 'WASI float: 5 2 -0.875\n' >"$BUILD/float-$level.expected"
  if ! cmp -s "$BUILD/float-$level.expected" "$BUILD/float-$level.actual"; then
    echo "WASI floating-point output failed at $opt" >&2
    diff -u "$BUILD/float-$level.expected" "$BUILD/float-$level.actual" >&2 || true
    exit 1
  fi
  echo "WASI floating-point control flow at $opt: passed"
done

"$ZINC" "$ROOT/tests/wasm/arguments.zn" --wasi -O0 -o "$BUILD/arguments.wasm"
"$NODE" "$ROOT/tests/wasm/run_wasi.mjs" "$BUILD/arguments.wasm" - 12 add 8 >"$BUILD/arguments.actual"
printf 'WASI argv: 4 12 add 8\n' >"$BUILD/arguments.expected"
cmp "$BUILD/arguments.expected" "$BUILD/arguments.actual"
echo 'WASI argc/argv startup: passed'

printf 'WASI allocation: @malloc( @realloc( passed\n' >"$BUILD/allocation.expected"
for level in 0 2; do
  "$ZINC" "$ROOT/tests/wasm/allocation.zn" --wasi "-O$level" -o "$BUILD/allocation-O$level.wasm"
  "$NODE" "$ROOT/tests/wasm/run_wasi.mjs" "$BUILD/allocation-O$level.wasm" >"$BUILD/allocation-O$level.actual"
  cmp "$BUILD/allocation.expected" "$BUILD/allocation-O$level.actual"
  echo "WASI allocation ABI, size overflow and literal preservation at -O$level: passed"
done

for level in 0 2; do
  "$ZINC" "$ROOT/tests/core/temp_blocks.zn" --wasi "-O$level" -o "$BUILD/temp-O$level.wasm"
  "$NODE" "$ROOT/tests/wasm/run_wasi.mjs" "$BUILD/temp-O$level.wasm" >"$BUILD/temp-O$level.actual"
  printf 'temp blocks: 0 wrong\n' >"$BUILD/temp.expected"
  cmp "$BUILD/temp.expected" "$BUILD/temp-O$level.actual"
  echo "WASI temp blocks at -O$level: passed"
done
# Automatic temp blocks, including the copy of a long array of strings.
"$ZINC" "$ROOT/tests/core/auto_temp.zn" --wasi -O2 -o "$BUILD/auto-temp.wasm"
"$NODE" "$ROOT/tests/wasm/run_wasi.mjs" "$BUILD/auto-temp.wasm" >"$BUILD/auto-temp.actual"
printf 'auto temp: 0 wrong\n' >"$BUILD/auto-temp.expected"
cmp "$BUILD/auto-temp.expected" "$BUILD/auto-temp.actual"
echo 'WASI automatic temp blocks: passed'
