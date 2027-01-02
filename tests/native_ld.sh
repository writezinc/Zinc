#!/bin/sh
# Run after make native-runtime. No GCC or Clang invocation is required.
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
ZINC="$ROOT/bin/zinc"
scratch=$(mktemp -d "${TMPDIR:-/tmp}/zn-ld.XXXXXX")
trap 'rm -rf "$scratch"' EXIT HUP INT TERM
cd "$scratch"
export ZINC_CC=/bin/false CLANG=/bin/false
"$ZINC" "$ROOT/examples/calculator.zn" --backend native-ld -o 'calc app'
test "$('./calc app' -6 mul 7)" = '-6 mul 7 = -42'
# A raw ld argument and a C library declaration must both reach the linker.
cat > math.zn <<'ZN'
link 'm'
extern fn sqrt [float x] float
fn main [] int [
    io.print sqrt 16.0
    = 0
]
ZN
"$ZINC" math.zn --backend native-ld --link-arg "--Map=$scratch/link map" -o math
test -s 'link map'
test "$(./math)" = 4
readelf -lW 'calc app' > headers
grep -q GNU_RELRO headers
grep -Eq 'GNU_STACK .* RW ' headers
readelf -d 'calc app' | grep -q BIND_NOW
if ZINC_LD=/bin/false "$ZINC" "$ROOT/examples/hello.zn" --backend native-ld -o 'calc app' >log 2>&1; then exit 1; fi
grep -F 'native C link failed' log >/dev/null
test "$('./calc app' -6 mul 7)" = '-6 mul 7 = -42'
test -z "$(find . -name '*.native-*' -print)"
"$ZINC" "$ROOT/tests/core/ffi/bytes_view.zn" --backend native-ld -o ffi
./ffi
"$ZINC" init app app >/dev/null
cp "$ROOT/examples/hello.zn" app/src/main.zn
"$ZINC" build app --backend native-ld -o program >/dev/null
test "$(./program)" = 'Hello, Zinc!'
"$ZINC" build app --backend native-ld -o program > cache
grep -F 'build cache hit' cache >/dev/null
if ZINC_LD=/bin/false "$ZINC" build app --backend native-ld -o program > log 2>&1; then exit 1; fi
test "$(./program)" = 'Hello, Zinc!'
if [ "${ZINC_TEST_NET:-0}" = 1 ]; then
    cat > network.zn <<'ZN'
fn main [] int [
    io.print net.call 'capabilities', '', '', '', ''
    = 0
]
ZN
    "$ZINC" network.zn --backend native-ld -o network
    ./network | grep -F '"ok":true' >/dev/null
fi
echo 'Direct ld linking, ELF protection, FFI, package caching and rollback passed'
