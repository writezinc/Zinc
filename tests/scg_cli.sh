#!/bin/sh
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
ZINC=${ZINC:-"$ROOT/bin/zinc"}
scratch=$(mktemp -d "${TMPDIR:-/tmp}/zinc-scg-cli.XXXXXX")
trap 'rm -rf "$scratch"' EXIT HUP INT TERM

cat > "$scratch/native.zn" <<'ZINC'
fn main [] int [ = 42 ]
ZINC
CLANG=/bin/false "$ZINC" "$scratch/native.zn" --backend scg -o "$scratch/native"
readelf -h "$scratch/native" | grep -q 'Type:.*EXEC'
status=0
"$scratch/native" || status=$?
test "$status" -eq 42

cat > "$scratch/batched.zn" <<'ZINC'
fn first [int x] int [ = second x ]
fn second [int x] int [ = third x ]
fn third [int x] int [ = x add 2 ]
fn main [] int [ float wide = 40 as float = first [wide as int] ]
ZINC
"$ZINC" "$scratch/batched.zn" --scg-batch-size 2 --backend scg -o "$scratch/batched"
status=0
"$scratch/batched" || status=$?
test "$status" -eq 42

CLANG=/bin/false "$ZINC" "$scratch/native.zn" --backend scg --scg-batch-size 64 -o "$scratch/direct-batched"
status=0
"$scratch/direct-batched" || status=$?
test "$status" -eq 42

cat > "$scratch/mixed.zn" <<'ZINC'
fn main [] int [
    float wide = 42 as float
    int narrowed = wide as int
    = narrowed
]
ZINC
"$ZINC" "$scratch/mixed.zn" --backend scg -O0 -o "$scratch/mixed"
status=0
"$scratch/mixed" || status=$?
test "$status" -eq 42

printf '%s\n' preserved > "$scratch/existing"
cat > "$scratch/loop.zn" <<'ZINC'
fn main [] int [
    int i = 0
    while [i lt 42] [ i = i add 1 ]
    = i
]
ZINC
if CLANG=/bin/false "$ZINC" "$scratch/loop.zn" --backend scg -o "$scratch/existing" > "$scratch/error" 2>&1; then
    printf '%s\n' 'SCG CLI unexpectedly succeeded with a failing linker' >&2
    exit 1
fi
grep -Fx preserved "$scratch/existing" >/dev/null

if "$ZINC" "$scratch/native.zn" --backend llvm -o "$scratch/invalid" > "$scratch/error" 2>&1; then
    printf '%s\n' 'unsupported backend value was accepted' >&2
    exit 1
fi
if "$ZINC" "$scratch/native.zn" --backend scg --native -o "$scratch/invalid" > "$scratch/error" 2>&1; then
    printf '%s\n' 'incompatible SCG options were accepted' >&2
    exit 1
fi
for invalid in 0 1 65 text; do
    if "$ZINC" "$scratch/native.zn" --backend scg --scg-batch-size "$invalid" -o "$scratch/invalid" > "$scratch/error" 2>&1; then
        printf '%s\n' 'invalid SCG batch size was accepted' >&2
        exit 1
    fi
done
if "$ZINC" "$scratch/native.zn" --scg-batch-size 2 -o "$scratch/invalid" > "$scratch/error" 2>&1; then
    printf '%s\n' 'SCG batch size without SCG backend was accepted' >&2
    exit 1
fi
if "$ZINC" "$scratch/native.zn" --backend scg --scg-batch-size 2 --scg-batch-size 3 -o "$scratch/invalid" > "$scratch/error" 2>&1; then
    printf '%s\n' 'duplicate SCG batch size was accepted' >&2
    exit 1
fi

printf '%s\n' 'SCG source CLI direct/mixed build and failure preservation: passed'
