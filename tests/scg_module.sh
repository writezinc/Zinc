#!/bin/sh
# Mixed SCG programs must behave like LLVM and native builds of the same source.
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
ZINC=${ZINC:-"$ROOT/bin/zinc"}
scratch=$(mktemp -d "${TMPDIR:-/tmp}/zinc-scg-module.XXXXXX")
trap 'rm -rf "$scratch"' EXIT HUP INT TERM

run() {
    name=$1
    shift
    ZINC_SCG_TRACE=1 "$ZINC" "$ROOT/tests/scg_boundary.zn" "$@" -o "$scratch/$name" > "$scratch/$name.log"
    status=0
    printf 'first\nsecond\nthird\n' | "$scratch/$name" a b > "$scratch/$name.out" || status=$?
    test "$status" -eq 42
    cmp "$scratch/llvm.out" "$scratch/$name.out"
}
ZINC_SCG_TRACE=1 "$ZINC" "$ROOT/tests/scg_boundary.zn" -o "$scratch/llvm" > /dev/null
printf 'first\nsecond\nthird\n' | "$scratch/llvm" a b > "$scratch/llvm.out" || test $? -eq 42
grep -Fx 'first|second|third' "$scratch/llvm.out" > /dev/null
run scg --backend scg
run scg-O3 --backend scg -O3
run scg-O0 --backend scg -O0
run native --backend native-cc
run auto --backend auto

# The interesting functions are really on different sides.
for owner in 'loop_sum: llvm (loop)' 'floats: llvm (called in a loop)' 'moved: llvm (float or struct ABI)' \
    'native_back: native' 'native_globals: native' 'native_line: native'; do
    grep -Fx "SCG owner $owner" "$scratch/scg.log" > /dev/null
done
grep -F ' llvm 0,' "$scratch/scg-O0.log" > /dev/null

# Dead code is dropped, and a Zinc function named like a C function does not
# replace the library's own.
cat > "$scratch/names.zn" <<'ZINC'
fn unused [int n] int [
    while [n gt 0] [ n = n sub 1 ]
    = n
]
fn strlen [str text] int [ = 99 ]
fn main [] int [
    int i = 0
    while [i lt 39] [ i = i add 1 ]
    int fake = strlen 'x'
    if [fake ne 99] [ = 1 ]
    = i add str.len 'abc'
]
ZINC
ZINC_SCG_TRACE=1 "$ZINC" "$scratch/names.zn" --backend scg -o "$scratch/names" > "$scratch/names.log"
grep -F 'unused 1' "$scratch/names.log" > /dev/null
status=0
"$scratch/names" || status=$?
test "$status" -eq 42

# auto falls back to LLVM only for native limits, and reports source errors once.
cat > "$scratch/long.zn" <<'ZINC'
fn main [] int [
    float x = 42.00000000000000000001
    = x as int
]
ZINC
if "$ZINC" "$scratch/long.zn" --backend native-cc -o "$scratch/long" > /dev/null 2>&1; then
    echo 'the native backend now accepts long float literals; update this test' >&2
    exit 1
fi
for backend in auto scg; do
    "$ZINC" "$scratch/long.zn" --backend "$backend" -o "$scratch/long" > "$scratch/long.log"
    test ! -s "$scratch/long.log"
    status=0
    "$scratch/long" || status=$?
    test "$status" -eq 42
done
printf 'fn main [] int [ = missing ]\n' > "$scratch/bad.zn"
if "$ZINC" "$scratch/bad.zn" --backend auto -o "$scratch/bad" > "$scratch/bad.log" 2>&1; then exit 1; fi
test "$(grep -c '^error:' "$scratch/bad.log")" -eq 1
CLANG=/bin/false "$ZINC" "$ROOT/examples/calculator.zn" --backend auto -o "$scratch/calc"
test "$("$scratch/calc" 6 mul 7)" = '6 mul 7 = 42'
if CLANG=/bin/false "$ZINC" "$ROOT/examples/calculator.zn" --backend auto --release -o "$scratch/calc" > /dev/null 2>&1; then
    echo 'auto --release did not use LLVM' >&2
    exit 1
fi

echo 'SCG module selection, cross-backend behavior and auto fallback: passed'
