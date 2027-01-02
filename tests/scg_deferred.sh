#!/bin/sh
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
ZINCC=${ZINCC:-"$ROOT/bin/zincc"}
CLANG=${CLANG:-clang}
scratch=$(mktemp -d "${TMPDIR:-/tmp}/zinc-scg-deferred.XXXXXX")
trap 'rm -rf "$scratch"' EXIT HUP INT TERM

cat > "$scratch/app.zn" <<'ZINC'
int base = 40
fn first [] int [
    io.print 'deferred'
    = second base
]
fn second [int value] int [ = value add 2 ]
fn main [] int [ = first [] ]
ZINC

env -u ZINC_SCG_DEFER -u ZINC_SCG_TRACE "$ZINCC" "$scratch/app.zn" "$scratch/eager.ll"
ZINC_SCG_DEFER=1 ZINC_SCG_TRACE=1 "$ZINCC" "$scratch/app.zn" "$scratch/deferred.ll" > "$scratch/trace"
test "$(wc -l < "$scratch/trace")" -eq 5
for mode in eager deferred; do
    "$CLANG" -Wno-override-module -O2 "$scratch/$mode.ll" \
        "$ROOT/runtime/zinc_runtime.ll" "$ROOT/runtime/zinc_bytes.ll" \
        "$ROOT/runtime/zinc_fs.ll" "$ROOT/runtime/zinc_fs_posix.ll" \
        "$ROOT/runtime/zinc_path.ll" "$ROOT/runtime/zinc_process_posix.ll" \
        -o "$scratch/$mode"
    status=0
    "$scratch/$mode" > "$scratch/$mode.out" || status=$?
    test "$status" -eq 42
done
cmp "$scratch/eager.out" "$scratch/deferred.out"
grep -Fx deferred "$scratch/deferred.out" >/dev/null

# Covers struct declarations, nested aggregate globals, strings, pointers,
# and functions that consume and return aggregates.
ZINC_SCG_DEFER=1 "$ZINCC" "$ROOT/tests/core/core_values.zn" "$scratch/aggregate.ll"
"$CLANG" -Wno-override-module -O2 "$scratch/aggregate.ll" \
    "$ROOT/runtime/zinc_runtime.ll" "$ROOT/runtime/zinc_bytes.ll" \
    "$ROOT/runtime/zinc_fs.ll" "$ROOT/runtime/zinc_fs_posix.ll" \
    "$ROOT/runtime/zinc_path.ll" "$ROOT/runtime/zinc_process_posix.ll" \
    -o "$scratch/aggregate"
"$scratch/aggregate"

cat > "$scratch/nested.zn" <<'ZINC'
struct Item [
    str name
    arr int 2 scores
]
arr Item 2 items = [Item ['Сайн🙂', [10, 11]], Item ['world', [20, 21]]]
arr str 2 messages = ['first', 'second']
fn main [] int [
    if [not str.eq items[0].name, 'Сайн🙂'] [ = 1 ]
    if [items[1].scores[1] ne 21] [ = 2 ]
    if [not str.eq messages[1], 'second'] [ = 3 ]
    = 0
]
ZINC
for mode in eager deferred; do
    if [ "$mode" = deferred ]; then
        ZINC_SCG_DEFER=1 "$ZINCC" "$scratch/nested.zn" "$scratch/nested-$mode.ll"
    else
        env -u ZINC_SCG_DEFER "$ZINCC" "$scratch/nested.zn" "$scratch/nested-$mode.ll"
    fi
    "$CLANG" -Wno-override-module -O2 "$scratch/nested-$mode.ll" \
        "$ROOT/runtime/zinc_runtime.ll" "$ROOT/runtime/zinc_bytes.ll" \
        "$ROOT/runtime/zinc_fs.ll" "$ROOT/runtime/zinc_fs_posix.ll" \
        "$ROOT/runtime/zinc_path.ll" "$ROOT/runtime/zinc_process_posix.ll" \
        -o "$scratch/nested-$mode"
    "$scratch/nested-$mode"
done

printf '%s\n' preserved > "$scratch/existing"
cat > "$scratch/bad.zn" <<'ZINC'
fn first [] int [ = 1 ]
fn main [] int [ = missing_value ]
ZINC
if ZINC_SCG_DEFER=1 ZINC_SCG_TRACE=1 "$ZINCC" "$scratch/bad.zn" "$scratch/existing" > "$scratch/error" 2>&1; then
    printf '%s\n' 'invalid program unexpectedly compiled' >&2
    exit 1
fi
grep -Fx preserved "$scratch/existing" >/dev/null
if grep -F 'SCG preflight' "$scratch/error" >/dev/null; then
    printf '%s\n' 'failed compilation emitted a partial plan' >&2
    exit 1
fi
for backend in native wasm; do
    if ZINC_SCG_DEFER=1 ZINC_BACKEND="$backend" "$ZINCC" "$scratch/app.zn" "$scratch/existing" > "$scratch/error" 2>&1; then
        printf '%s\n' 'unsupported deferred backend unexpectedly compiled' >&2
        exit 1
    fi
    grep -F 'SCG deferred emission currently requires the LLVM backend' "$scratch/error" >/dev/null
    grep -Fx preserved "$scratch/existing" >/dev/null
done

printf '%s\n' 'SCG deferred LLVM emission and failure handling: passed'
