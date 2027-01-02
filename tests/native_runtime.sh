#!/bin/sh
# Check the same C ABI against both Zinc-generated runtime formats.
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
d=$(mktemp -d "${TMPDIR:-/tmp}/zn-core.XXXXXX")
trap 'rm -rf "$d"' EXIT HUP INT TERM
ZINC_BACKEND=native-runtime "$ROOT/bin/zincc" "$ROOT/runtime/core.zn" "$d/core.o"
cmp "$ROOT/build/zinc-core.o" "$d/core.o"
nm -g --defined-only "$d/core.o" | awk '$2=="T" {print $3}' | sort > "$d/exports"
awk '/^fn zn_/ {print $2}' "$ROOT/runtime/core.zn" | sort > "$d/expected"
cmp "$d/expected" "$d/exports"
if nm -u "$d/core.o" | awk '{print $NF}' | grep -Ev '^(calloc|reallocarray|free|strlen|fork|execvp|getenv|snprintf)$'; then exit 1; fi
ZINC_BACKEND=native-runtime-shared "$ROOT/bin/zincc" "$ROOT/runtime/core.zn" "$d/core.so"
nm -D --defined-only "$d/core.so" | awk '$2=="T" {print $3}' | sort > "$d/shared"
cmp "$d/expected" "$d/shared"
readelf -hlWd "$d/core.so" >"$d/elf"
grep -Eq 'Type: +DYN' "$d/elf"
grep -q GNU_RELRO "$d/elf"
grep -q BIND_NOW "$d/elf"
grep -Eq 'GNU_STACK .* RW ' "$d/elf"
test "$(grep -c NEEDED "$d/elf")" = 1
grep -F 'Shared library: [libc.so.6]' "$d/elf" >/dev/null
if grep -Eq 'INTERP|RWE|TEXTREL' "$d/elf"; then exit 1; fi
cat >"$d/unresolved.zn" <<'ZN'
extern fn unknown_runtime_call [] int
fn zn_test [] int [ = unknown_runtime_call [] ]
ZN
cp "$d/core.so" "$d/saved.so"
if ZINC_BACKEND=native-runtime-shared "$ROOT/bin/zincc" "$d/unresolved.zn" "$d/core.so" >"$d/log" 2>&1; then exit 1; fi
grep -q unknown_runtime_call "$d/log"
cmp "$d/saved.so" "$d/core.so"
# The loader must rebase absolute data pointers even in a library that
# imports no functions. The caller checks the relocated string at runtime.
cat >"$d/pointer.zn" <<'ZN'
str label = 'relocated'
fn zn_label [] str [ = label ]
ZN
cat >"$d/pointer.c" <<'C'
#include <string.h>
extern const char *zn_label(void);
int main(void) { return strcmp(zn_label(), "relocated") != 0; }
C
ZINC_BACKEND=native-runtime-shared "$ROOT/bin/zincc" "$d/pointer.zn" "$d/pointer.so"
readelf -rW "$d/pointer.so" | grep -q R_X86_64_RELATIVE
"${ZINC_CC:-gcc}" "$d/pointer.c" "$d/pointer.so" -o "$d/pointer"
"$d/pointer"
printf 'fn main [] int [ = 0 ]\n' > "$d/bad.zn"
if ZINC_BACKEND=native-runtime "$ROOT/bin/zincc" "$d/bad.zn" "$d/core.o" >"$d/log" 2>&1; then exit 1; fi
cmp "$ROOT/build/zinc-core.o" "$d/core.o"
"${ZINC_CC:-gcc}" -std=c11 -Wall -Wextra -Werror "$ROOT/tests/native_runtime.c" "$d/core.o" -o "$d/test"
timeout 15 "$d/test"
"${ZINC_CC:-gcc}" -std=c11 -Wall -Wextra -Werror "$ROOT/tests/native_runtime.c" "$d/core.so" -o "$d/shared-test"
timeout 15 "$d/shared-test"
echo 'Zinc runtime exports, ELF protections, filesystem, processes and C ABI passed'
