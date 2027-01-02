#!/bin/sh
# A seed that already understands the selected backend is the only Zinc prerequisite.
set -eu
cd "$(dirname "$0")/.."
mkdir -p build
seed=${ZINC_NATIVE_SEED:-build/zincc}
if [ ! -x "$seed" ]; then
    echo 'Run make compiler once or set ZINC_NATIVE_SEED to a compatible compiler.' >&2
    exit 2
fi
work=$(mktemp -d build/native-bootstrap.XXXXXX)
trap 'rm -rf "$work"' EXIT HUP INT TERM
export ZINC_ROOT="$PWD" ZINC_BACKEND="${1:-native-cc}" CLANG=/bin/false
suffix=native
if [ "$ZINC_BACKEND" = native-dynamic ]; then
    if [ ! -s build/libzinc-native.so ]; then
        echo 'Run make native-shared-runtime first.' >&2
        exit 2
    fi
    suffix=dynamic
    export ZINC_CC=/bin/false ZINC_LD=/bin/false
elif [ "$ZINC_BACKEND" = native-ld ]; then
    if [ ! -s build/zinc-native.o ]; then
        echo 'Run make native-runtime before a direct ld bootstrap.' >&2
        exit 2
    fi
    export ZINC_CC=/bin/false
fi
unset ZINC_SCG_DEFER ZINC_SCG_OBJECT ZINC_SCG_SPLIT_DIR ZINC_SCG_BATCH_SIZE
while IFS= read -r file || [ -n "$file" ]; do
    case "$file" in ''|'#'*) continue ;; esac
    cat "$file"
    printf '\n'
done <compiler/sources.list >"$work/compiler.zn"
build_stage() {
    echo "Building native $2 with $1"
    "$1" "$work/compiler.zn" "$work/$2"
    if [ ! -x "$work/$2" ]; then
        echo 'The seed must support the selected native backend.' >&2
        exit 1
    fi
}
build_stage "$seed" stage1
build_stage "$work/stage1" stage2
build_stage "$work/stage2" stage3
cmp "$work/stage2" "$work/stage3"
if [ "$ZINC_BACKEND" = native-dynamic ]; then
    ZINC_BACKEND=native-runtime-shared "$work/stage3" runtime/core.zn "$work/runtime.so"
    cmp build/libzinc-native.so "$work/runtime.so"
    echo 'Stage 3 reproduced the Zinc shared runtime byte for byte.'
fi
"$work/stage3" tools/zinc_driver.zn "$work/driver"
"$work/driver" --help >/dev/null
"$work/stage3" tests/core/ffi/bytes_view.zn "$work/ffi"
"$work/ffi"
ZINC_BACKEND=native "$work/stage3" examples/calculator.zn "$work/calculator"
test "$("$work/calculator" -6 mul 7)" = '-6 mul 7 = -42'
mv -f "$work/stage3" "build/zincc-$suffix"
mv -f "$work/driver" "build/zinc-driver-$suffix"
echo 'Native compiler stages 2 and 3 are identical. Native driver, FFI and standalone calculator passed.'
