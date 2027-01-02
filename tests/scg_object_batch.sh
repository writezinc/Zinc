#!/bin/sh
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
ZINC=${ZINC:-"$ROOT/bin/zinc"}
CLANG=${CLANG:-clang}
scratch=$(mktemp -d "${TMPDIR:-/tmp}/zinc-scg-object-batch.XXXXXX")
trap 'rm -rf "$scratch"' EXIT HUP INT TERM
"$ZINC" "$ROOT/tests/scg_object_batch.zn" -o "$scratch/writer"
"$scratch/writer" "$scratch/batch.o"
readelf -h "$scratch/batch.o" | grep -q 'Type:.*REL'
readelf -sW "$scratch/batch.o" | grep -q 'GLOBAL.*batch_caller$'
readelf -sW "$scratch/batch.o" | grep -q 'GLOBAL.*batch_leaf$'
readelf -sW "$scratch/batch.o" | grep -q 'GLOBAL.*batch_external$'
readelf -rW "$scratch/batch.o" | grep -q 'R_X86_64_PLT32.*batch_leaf.*- 4'
readelf -rW "$scratch/batch.o" | grep -q 'R_X86_64_PLT32.*external_compute.*- 4'
cat > "$scratch/main.c" <<'C'
int batch_caller(void);
int batch_external(void);
int external_compute(void) { return 42; }
int main(void) { return batch_caller() != 42 || batch_external() != 42; }
C
"$CLANG" -Wl,--fatal-warnings "$scratch/main.c" "$scratch/batch.o" -o "$scratch/app"
"$scratch/app"
printf '%s\n' 'SCG multi-function object symbols and relocations: passed'
