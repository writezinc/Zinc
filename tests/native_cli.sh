#!/bin/sh
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
ZINC=${ZINC:-"$ROOT/bin/zinc"}
scratch=$(mktemp -d "${TMPDIR:-/tmp}/zinc-native.XXXXXX")
trap 'rm -rf "$scratch"' EXIT HUP INT TERM

# Keep the launcher independent of the caller's cwd and the host linker.
cd "$scratch"
export CLANG=/bin/false
"$ZINC" "$ROOT/examples/calculator.zn" --backend native --depfile deps -o 'calc app'
grep -F 'calculator.zn' deps >/dev/null
test "$("./calc app" -7 mul 6)" = '-7 mul 6 = -42'
printf '  6 mul 7  \nexit\n' | timeout 5 './calc app' > output
grep -Fx '6 mul 7 = 42' output >/dev/null
status=0
'./calc app' 4 div 0 > output || status=$?
test "$status" -eq 2
grep -F 'cannot divide by zero' output >/dev/null
readelf -lW 'calc app' > headers
test "$(grep -c ' LOAD ' headers)" -eq 2
grep -E 'LOAD .* R E +0x1000' headers >/dev/null
grep -E 'LOAD +0x[0-9a-f]+000 .* RW +0x1000' headers >/dev/null
grep -E 'GNU_STACK .* RW ' headers >/dev/null
if grep -E 'INTERP|RWE' headers; then exit 1; fi

# Stress both buffers, a frame well past 512 slots and absolute pointers
# into a data segment spanning multiple pages.
{
    printf "str text = '"
    awk 'BEGIN { for (i = 0; i < 5000; i++) printf "a" }'
    printf "Z'\n"
    printf 'fn main [int argc, ptr str argv] int [\n    int n = argc\n'
    awk 'BEGIN { for (i = 0; i < 530; i++) print "    n = n add 1" }'
    printf '    if [n ne 531 or str.at text, 5000 ne 90] [ = 1 ]\n    = 0\n]\n'
} > large.zn
"$ZINC" large.zn --backend native -o large
./large

# Anonymous mappings are zero-filled on demand. Touch only the first and
# last pages, then require rejection before the oversized copy starts.
cat > limits.zn <<'ZN'
fn main [] int [
    bytes empty = bytes.alloc [0 sub 1]
    if [not empty or bytes.len empty ne 0] [ = 1 ]
    bytes.free empty
    bytes data = bytes.alloc 1073741824
    if [not data] [ = 77 ]
    if [bytes.at data, 1073741823 ne 0] [ = 2 ]
    bytes joined = bytes.concat data, data
    if [joined] [ = 3 ]
    bytes.free data
    = 0
]
ZN
"$ZINC" limits.zn --backend native -o limits
status=0
./limits || status=$?
case $status in
    0) ;;
    77) echo 'Skipped bytes.concat limit check because virtual memory is limited' ;;
    *) echo "bytes limit check failed with status $status" >&2; exit 1 ;;
esac

printf 'preserved\n' > existing
printf 'fn main [] int [ io.print 1.5 = 0 ]\n' > unsupported.zn
if "$ZINC" unsupported.zn --backend native -o existing >error 2>&1; then exit 1; fi
grep -F 'float.str' error >/dev/null
printf 'struct Big [ arr int 1073741824 items ]\nfn main [] int [ ptr Big p = sys.alloc 1 = 0 ]\n' > overflow.zn
if "$ZINC" overflow.zn --backend native -o existing >error 2>&1; then exit 1; fi
grep -F 'array size overflow' error >/dev/null
if "$ZINC" "$ROOT/tests/core/ffi/bytes_view.zn" --backend native -o existing >error 2>&1; then exit 1; fi
grep -F 'memcmp' error >/dev/null
printf 'fn wrong [] int [ = 42 ]\n' > missing.zn
if "$ZINC" missing.zn --backend native -o existing >error 2>&1; then exit 1; fi
grep -F 'main function is required' error >/dev/null
printf 'fn main [] int [ = 0 ]\n' > basic.zn
for flag in --native --wasi '--scg-batch-size 2' '--backend scg' '--link-arg -lm' '--emit-llvm ir' '--emit-wasm-object obj'; do
    if "$ZINC" basic.zn --backend native $flag -o existing >error 2>&1; then exit 1; fi
done
grep -Fx preserved existing >/dev/null
mkdir destination
if "$ZINC" basic.zn --backend native -o destination >error 2>&1; then exit 1; fi
grep -F 'could not publish executable' error >/dev/null
test -z "$(find . -name '*.native-*' -print)"

"$ZINC" init app app >/dev/null
cp basic.zn app/src/main.zn
"$ZINC" build app --backend native -o app-bin >/dev/null
./app-bin
"$ZINC" build app --backend native -o app-bin > status
grep -F 'build cache hit' status >/dev/null
# A default LLVM build must invoke the failing linker, never reuse the ELF.
if "$ZINC" build app -o app-bin >error 2>&1; then exit 1; fi
./app-bin
printf '%s\n' 'Native driver, protected ELF layout, large frames and package cache: passed'
