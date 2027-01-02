#!/bin/sh
# Requires make native-shared-runtime and a compiler with native-dynamic.
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
scratch=$(mktemp -d "${TMPDIR:-/tmp}/zn-dynamic.XXXXXX")
trap 'rm -rf "$scratch"' EXIT HUP INT TERM
cd "$scratch"
ZINC="$ROOT/bin/zinc"
export ZINC_CC=/bin/false CLANG=/bin/false ZINC_LD=/bin/false
"$ZINC" "$ROOT/examples/calculator.zn" --backend native-dynamic -o 'calc app'
test "$('./calc app' -6 mul 7)" = '-6 mul 7 = -42'
readelf -lWd 'calc app' > headers
grep -F "$ROOT/build/libzinc-native.so" headers >/dev/null
grep -q BIND_NOW headers
grep -q GNU_RELRO headers
grep -Eq 'GNU_STACK .* RW ' headers
if grep -Eq 'TEXTREL|RWE' headers; then exit 1; fi

# Restrict direct compiler execution to the output permission helper.
mkdir helpers
ln -s "$(command -v chmod)" helpers/chmod
compiler="$ROOT/build/zincc"
if [ "${ZINC_NATIVE_HOST:-}" = dynamic ]; then compiler="$ROOT/build/zincc-dynamic"; fi
# Rebuild the runtime from source with no tools on PATH and no runtime in
# ZINC_ROOT. The running compiler may already have loaded its own runtime.
mkdir empty
PATH="$scratch/empty" ZINC_ROOT="$scratch" ZINC_BACKEND=native-runtime-shared "$compiler" "$ROOT/runtime/core.zn" rebuilt.so
cmp "$ROOT/build/libzinc-native.so" rebuilt.so
PATH="$scratch/helpers" ZINC_ROOT="$ROOT" ZINC_BACKEND=native-dynamic "$compiler" "$ROOT/examples/calculator.zn" second
cmp 'calc app' second
if ZINC_ROOT="$scratch" ZINC_BACKEND=native-dynamic "$compiler" "$ROOT/examples/calculator.zn" second >log 2>&1; then exit 1; fi
grep -q native-shared-runtime log
cmp 'calc app' second

cat > unsupported.zn <<'ZN'
extern fn unknown_external [] int
fn main [] int [ = unknown_external [] ]
ZN
if "$ZINC" unsupported.zn --backend native-dynamic -o second >log 2>&1; then exit 1; fi
grep -q unknown_external log
cmp 'calc app' second
if "$ZINC" "$ROOT/examples/hello.zn" --backend native-dynamic --link-arg -lm -o second >log 2>&1; then exit 1; fi
cmp 'calc app' second

"$ZINC" "$ROOT/tests/core/ffi/bytes_view.zn" --backend native-dynamic -o view
./view
"$ZINC" init app app >/dev/null
cp "$ROOT/examples/hello.zn" app/src/main.zn
"$ZINC" build app --backend native-dynamic -o hello >/dev/null
test "$(./hello)" = 'Hello, Zinc!'
"$ZINC" build app --backend native-dynamic -o hello >cache
grep -q 'build cache hit' cache
echo 'Built-in dynamic linker, restricted PATH, ELF permissions, FFI, rollback and cache passed'
