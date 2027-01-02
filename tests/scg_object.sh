#!/bin/sh
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
ZINC=${ZINC:-"$ROOT/bin/zinc"}
CLANG=${CLANG:-clang}
scratch=$(mktemp -d "${TMPDIR:-/tmp}/zinc-scg-object.XXXXXX")
trap 'rm -rf "$scratch"' EXIT HUP INT TERM
"$ZINC" "$ROOT/tests/scg_object.zn" -o "$scratch/writer"
"$scratch/writer" "$scratch/native.o" "$scratch/leaf.o"
readelf -h "$scratch/native.o" | grep -q 'Type:.*REL'
readelf -sW "$scratch/native.o" | grep -q 'GLOBAL.*native_compute'
readelf -sW "$scratch/native.o" | grep -q 'GLOBAL.*UND.*external_compute'
readelf -rW "$scratch/native.o" | grep -q 'R_X86_64_PLT32.*external_compute.*- 4'
cat > "$scratch/host.c" <<'C'
int native_compute(void);
int external_compute(void) { return 42; }
int main(void) { return native_compute() == 42 ? 0 : 1; }
C
"$CLANG" -Wl,--fatal-warnings "$scratch/host.c" "$scratch/native.o" -o "$scratch/app"
"$scratch/app"
cat > "$scratch/host-leaf.c" <<'C'
int native_compute(void);
int main(void) { return native_compute() == 42 ? 0 : 1; }
C
"$CLANG" -Wl,--fatal-warnings "$scratch/host-leaf.c" "$scratch/native.o" "$scratch/leaf.o" -o "$scratch/app-leaf"
"$scratch/app-leaf"
printf '%s\n' 'SCG x86-64 relocatable object and external call: passed'
