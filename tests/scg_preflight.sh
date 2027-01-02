#!/bin/sh
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
ZINCC=${ZINCC:-"$ROOT/bin/zincc"}
scratch=$(mktemp -d "${TMPDIR:-/tmp}/zinc-scg-preflight.XXXXXX")
trap 'rm -rf "$scratch"' EXIT HUP INT TERM

cat > "$scratch/fixture.zn" <<'ZINC'
fn answer [] int [ = 42 ]
fn floating [float value] float [ = value ]
fn main [] int [ = answer [] ]
ZINC

env -u ZINC_SCG_TRACE "$ZINCC" "$scratch/fixture.zn" "$scratch/normal.ll" > "$scratch/normal.log"
ZINC_SCG_TRACE=1 "$ZINCC" "$scratch/fixture.zn" "$scratch/traced.ll" > "$scratch/trace.log"
cmp "$scratch/normal.ll" "$scratch/traced.ll"
test ! -s "$scratch/normal.log"
grep -Fx 'SCG preflight answer: native-candidate' "$scratch/trace.log" >/dev/null
grep -Fx 'SCG preflight floating: not-classified-native' "$scratch/trace.log" >/dev/null
grep -Fx 'SCG preflight main: not-classified-native' "$scratch/trace.log" >/dev/null
grep -Fx 'SCG fallback floating: return type is outside the integer ABI' "$scratch/trace.log" >/dev/null
grep -Fx 'SCG fallback main: entry point is not emitted as a relocatable function' "$scratch/trace.log" >/dev/null
test "$(wc -l < "$scratch/trace.log")" -eq 5

env -u ZINC_SCG_TRACE ZINC_BACKEND=wasm "$ZINCC" "$scratch/fixture.zn" "$scratch/normal.wasm"
ZINC_SCG_TRACE=1 ZINC_BACKEND=wasm "$ZINCC" "$scratch/fixture.zn" "$scratch/traced.wasm" > "$scratch/wasm.log"
cmp "$scratch/normal.wasm" "$scratch/traced.wasm"
grep -Fx 'SCG preflight answer: native-candidate' "$scratch/wasm.log" >/dev/null

cat > "$scratch/native.zn" <<'ZINC'
fn answer [] int [ = 42 ]
fn main [] int [ = answer [] ]
ZINC
env -u ZINC_SCG_TRACE ZINC_BACKEND=native "$ZINCC" "$scratch/native.zn" "$scratch/native"
ZINC_SCG_TRACE=1 ZINC_BACKEND=native "$ZINCC" "$scratch/native.zn" "$scratch/native-traced" > "$scratch/native.log"
cmp "$scratch/native" "$scratch/native-traced"
grep -Fx 'SCG preflight answer: native-candidate' "$scratch/native.log" >/dev/null
status=0
"$scratch/native-traced" || status=$?
test "$status" -eq 42

cat > "$scratch/invalid.zn" <<'ZINC'
fn answer [] int [ = 42 ]
fn main [] int [ = missing_value ]
ZINC
if ZINC_SCG_TRACE=1 "$ZINCC" "$scratch/invalid.zn" "$scratch/invalid.ll" > "$scratch/invalid.log" 2>&1; then
    printf '%s\n' 'invalid program unexpectedly compiled' >&2
    exit 1
fi
if grep -F 'SCG preflight' "$scratch/invalid.log" >/dev/null; then
    printf '%s\n' 'failed compilation emitted a partial SCG plan' >&2
    exit 1
fi

printf '%s\n' 'SCG preflight observes optimized IR without changing code generation: passed'
