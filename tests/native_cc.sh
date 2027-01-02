#!/bin/sh
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
sh "$ROOT/tests/native_runtime.sh"
ZINC="$ROOT/bin/zinc"
scratch=$(mktemp -d "${TMPDIR:-/tmp}/zn-link.XXXXXX")
trap 'rm -rf "$scratch"' EXIT HUP INT TERM
cd "$scratch"
export CLANG=/bin/false
cat > helper.c <<'C'
#include <string.h>
double mixed(long a, double x, int b, const char *s, int c, int d, int e,
             long f, double y, double z, double h, double i, double j,
             double k, double l, double m, int g) {
    if (a != -1 || b != 2 || strcmp(s,"text") || c != 3 || d != 4 ||
        e != 5 || f != -6 || g != 7 || x != 1 || y != 2 || z != 3 ||
        h != 4 || i != 5 || j != 6 || k != 7 || l != 8 || m != 9)
        return -1;
    return 42.5;
}
C
"${ZINC_CC:-gcc}" -c helper.c -o "helper file.o"
cat > ffi.zn <<'ZN'
link 'm'
extern fn sqrt [float n] float
extern fn mixed [long a, float x, int b, str s, int c, int d, int e, long f, float y, float z, float h, float i, float j, float k, float l, float m, int g] float
fn early [] str [ = later ]
str later = 'text'
fn main [] int [
    if [sqrt 16.0 ne 4.0] [ = 1 ]
    float value = mixed [0 sub 1], 1.0, 2, [early []], 3, 4, 5, [0 sub 6], 2.0, 3.0, 4.0, 5.0, 6.0, 7.0, 8.0, 9.0, 7
    if [value mod 5.0 ne 2.5] [ = 3 ]
    io.print value
    if [value ne 42.5] [ = 2 ]
    = 0
]
ZN
# Emit a deterministic relocatable program without an assembler or C compiler.
ZINC_CC=/bin/false "$ZINC" ffi.zn --backend native-object --depfile deps -o 'ffi app.o'
test ! -x 'ffi app.o'
grep -F 'ffi.zn' deps >/dev/null
ZINC_CC=/bin/false "$ZINC" ffi.zn --backend native-object -o ffi.o
cmp ffi.o 'ffi app.o'
readelf -hSWrs ffi.o > headers
grep -Eq 'Type: +REL ' headers
grep -F '.note.GNU-stack' headers
grep -E 'R_X86_64_PLT32 .*mixed - 4' headers
grep -E 'R_X86_64_PC32 .*\.data' headers >/dev/null
grep -E 'R_X86_64_64 .*\.data' headers >/dev/null
grep -E 'FUNC +GLOBAL +DEFAULT +1 main$' headers
"${ZINC_CC:-gcc}" -no-pie ffi.o "helper file.o" "$ROOT/build/zinc-core.o" -lm -o manual
test "$(./manual)" = 42.5
if "$ZINC" ffi.zn --backend native-object --link-arg -lm -o ffi.o >log 2>&1; then exit 1; fi
cmp ffi.o 'ffi app.o'
# No globals or external calls. Both RELA sections may be empty.
ZINC_CC=/bin/false "$ZINC" "$ROOT/tests/core/native_return_42.zn" --backend native-object -o bare.o
"${ZINC_CC:-gcc}" -no-pie bare.o -o bare
status=0
./bare || status=$?
test "$status" -eq 42
readelf -lW bare | grep -E 'GNU_STACK .* RW ' >/dev/null
echo 'Direct ELF relocations, deterministic output and manual linking passed'
"$ZINC" ffi.zn --backend native-cc --link-arg "$scratch/helper file.o" -o 'ffi app'
test "$('./ffi app')" = 42.5
if "$ZINC" ffi.zn --backend native-cc -o 'ffi app' >log 2>&1; then exit 1; fi
grep -F 'mixed' log >/dev/null
test "$('./ffi app')" = 42.5
test -z "$(find . -name '*.native-*' -print)"
"$ZINC" "$ROOT/tests/core/ffi/bytes_view.zn" --backend native-cc -o view
./view
"$ZINC" init app app >/dev/null
cp ffi.zn app/src/main.zn
"$ZINC" build app --backend native-cc --link-arg "$scratch/helper file.o" -o app-bin >/dev/null
test "$(./app-bin)" = 42.5
echo 'C ABI register and stack arguments, libm, package linking and rollback passed'

# Keep ordinary programs independent of optional networking libraries.
ldd view > libs
if grep -q libcurl libs; then exit 1; fi
if [ "${ZINC_TEST_NET:-0}" = 1 ]; then
    cat > network.zn <<'ZN'
fn main [] int [
    str capabilities = net.call 'capabilities', '', '', '', ''
    io.print capabilities
    = 0
]
ZN
    "$ZINC" network.zn --backend native-cc -o network
    ./network | grep -F '"ok":true' >/dev/null
    echo 'Local network runtime capabilities passed'
fi
