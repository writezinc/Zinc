#!/bin/sh
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
CLANG=${CLANG:-clang}
BUILD=${BUILD:-"$ROOT/build/wasm-object"}
mkdir -p "$BUILD"

"$ROOT/bin/zinc" "$ROOT/tests/core/native_heavy_arithmetic.zn" \
  --emit-wasm-object "$BUILD/heavy-arithmetic.o"

MAGIC=$(od -An -tx1 -N4 "$BUILD/heavy-arithmetic.o" | tr -d ' \n')
if [ "$MAGIC" != "0061736d" ]; then
  echo "expected WebAssembly object magic 0061736d, got $MAGIC" >&2
  exit 1
fi

echo 'WASI-target WebAssembly object emission: passed'
