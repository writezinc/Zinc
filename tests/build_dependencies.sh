#!/bin/sh
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
mkdir -p "$ROOT/build"
TEST_ROOT=$(mktemp -d "$ROOT/build/make-dependencies.XXXXXX")
trap 'rm -rf "$TEST_ROOT"' EXIT HUP INT TERM

cp "$ROOT/Makefile" "$TEST_ROOT/Makefile"
mkdir -p "$TEST_ROOT/compiler"
cp "$ROOT/compiler/sources.list" "$TEST_ROOT/compiler/sources.list"
sed 's/^[[:space:]]*//; s/[[:space:]]*$//; /^#/d; /^$/d' "$ROOT/compiler/sources.list" | while IFS= read -r file; do
    mkdir -p "$TEST_ROOT/$(dirname -- "$file")"
    : > "$TEST_ROOT/$file"
done
for file in tools/zinc_build.zn tools/zinc_driver.zn tools/zinc_seed.zn \
    bootstrap/seed/zinc-linux-x86_64 runtime/core.zn runtime/zinc_runtime.ll runtime/zinc_bytes.ll \
    runtime/zinc_fs.ll runtime/zinc_fs_posix.ll runtime/zinc_path.ll runtime/zinc_process_posix.ll; do
    mkdir -p "$TEST_ROOT/$(dirname -- "$file")"
    : > "$TEST_ROOT/$file"
done
mkdir "$TEST_ROOT/build"
: > "$TEST_ROOT/build/zinc-build"

restore_outputs() {
    for file in .compiler.stamp zincc zinc-driver zincc.verified .selfhost-verified zinc-seed; do
        : > "$TEST_ROOT/build/$file"
    done
}
restore_outputs

dry_run() {
    # This synthetic graph deliberately uses its own parallelism, not the
    # caller's jobserver or command-line variable overrides.
    MAKEFLAGS= MFLAGS= make --no-print-directory -C "$TEST_ROOT" -n -j8 compiler "$@" > "$TEST_ROOT/plan"
}
assert_rebuilds() {
    count=$(grep -c '^ZINC_SEED=.*build/zinc-build$' "$TEST_ROOT/plan" || true)
    if [ "$count" -ne "$1" ]; then
        cat "$TEST_ROOT/plan" >&2
        echo "expected $1 compiler rebuilds, found $count" >&2
        exit 1
    fi
}

dry_run
assert_rebuilds 0

for artifact in zincc zinc-driver zincc.verified .selfhost-verified; do
    rm "$TEST_ROOT/build/$artifact"
    dry_run
    assert_rebuilds 1
    restore_outputs
done

# Multiple absent outputs must still share a single build with parallel Make.
rm "$TEST_ROOT/build/zincc" "$TEST_ROOT/build/zinc-driver" "$TEST_ROOT/build/.selfhost-verified"
dry_run
assert_rebuilds 1
restore_outputs

# The exporter can be recovered or edited independently of a compiler rebuild.
rm "$TEST_ROOT/build/zinc-seed"
dry_run
assert_rebuilds 0
grep -F 'build/zinc-driver tools/zinc_seed.zn -o build/zinc-seed.next' "$TEST_ROOT/plan" >/dev/null
restore_outputs
dry_run -W tools/zinc_seed.zn
assert_rebuilds 0
grep -F 'build/zinc-driver tools/zinc_seed.zn -o build/zinc-seed.next' "$TEST_ROOT/plan" >/dev/null

dry_run -W compiler/src/core/state.zn
assert_rebuilds 1
dry_run -W compiler/src/not-listed.zn
assert_rebuilds 0

echo 'Missing build outputs, parallel rebuild and exporter dependency checks: passed'
