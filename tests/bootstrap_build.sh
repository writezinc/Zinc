#!/bin/sh
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
BUILDER=${ZINC_BUILD_TEST_BINARY:-"$ROOT/build/zinc-build"}
SEED_TOOL=${ZINC_SEED_TEST_BINARY:-"$ROOT/build/zinc-seed"}
TEST_ROOT=$(mktemp -d "$ROOT/build/bootstrap-tests.XXXXXX")
RUNNING_BUILD=''
HELD_ROOT=''
cleanup() {
    if [ -n "$RUNNING_BUILD" ]; then
        touch "$HELD_ROOT/build/release-seed"
        kill "$RUNNING_BUILD" 2>/dev/null || true
        wait "$RUNNING_BUILD" 2>/dev/null || true
    fi
    rm -rf "$TEST_ROOT"
}
trap cleanup EXIT HUP INT TERM
export BOOTSTRAP_COMPILER_FIXTURE="$ROOT/tests/bootstrap/fake_compiler.sh"
FAULT_LIBRARY="$TEST_ROOT/fail-rename.so"
"${BOOTSTRAP_TEST_CC:-clang}" -shared -fPIC "$ROOT/tests/bootstrap/fail_rename.c" -ldl -o "$FAULT_LIBRARY"

expect_mode() {
    actual=$(stat -c '%a' "$2")
    if [ "$actual" != "$1" ]; then
        echo "$2: expected mode $1, got $actual" >&2
        exit 1
    fi
}

run_case() {
    case_name=$1
    mode=$2
    expected=$3
    previous=${4:-present}
    CASE_ROOT="$TEST_ROOT/$case_name"
    mkdir -p "$CASE_ROOT/compiler/src" "$CASE_ROOT/tools" "$CASE_ROOT/build"
    if [ "$mode" != missing-manifest ]; then
        printf 'compiler/src/main.zn\n' > "$CASE_ROOT/compiler/sources.list"
    fi
    printf 'fn main [] int [ = 0 ]\n' > "$CASE_ROOT/compiler/src/main.zn"
    cp "$CASE_ROOT/compiler/src/main.zn" "$CASE_ROOT/tools/zinc_driver.zn"
    cp "$ROOT/tests/bootstrap/fake_compiler.sh" "$CASE_ROOT/seed"
    cp "$ROOT/tests/bootstrap/fake_clang.sh" "$CASE_ROOT/clang"
    chmod +x "$CASE_ROOT/seed" "$CASE_ROOT/clang"
    if [ "$previous" = present ]; then
        printf 'previous compiler\n' > "$CASE_ROOT/build/zincc"
        printf 'previous driver\n' > "$CASE_ROOT/build/zinc-driver"
        printf 'previous verification snapshot\n' > "$CASE_ROOT/build/zincc.verified"
        chmod 751 "$CASE_ROOT/build/zincc"
        chmod 711 "$CASE_ROOT/build/zinc-driver"
        chmod 640 "$CASE_ROOT/build/zincc.verified"
    fi
    printf 'linked-stages-v1\n' > "$CASE_ROOT/build/.selfhost-verified"
    export BOOTSTRAP_TRACE="$CASE_ROOT/trace"
    : > "$BOOTSTRAP_TRACE"
    if [ "$mode" = missing-source ]; then
        printf 'compiler/src/missing.zn\n' >> "$CASE_ROOT/compiler/sources.list"
    fi
    fail_rename=''
    case "$mode" in
        compiler-publish-failure) fail_rename=build/zincc.next ;;
        driver-publish-failure) fail_rename=build/zinc-driver.next ;;
        proof-publish-failure) fail_rename=build/zincc.verified.next ;;
        marker-publish-failure) fail_rename=build/.selfhost-verified.next ;;
        driver-backup-failure) fail_rename=build/zinc-driver ;;
        proof-backup-failure) fail_rename=build/zincc.verified ;;
        proof-stage-failure) mkdir "$CASE_ROOT/build/zincc.verified.next" ;;
        marker-stage-failure) mkdir "$CASE_ROOT/build/.selfhost-verified.next" ;;
        interrupted-publication)
            printf 'interrupted generation\n' > "$CASE_ROOT/build/zincc.previous"
            ;;
    esac
    if (cd "$CASE_ROOT" && LD_PRELOAD="$FAULT_LIBRARY" BOOTSTRAP_FAIL_RENAME_FROM="$fail_rename" ZINC_SEED=./seed CLANG=./clang BOOTSTRAP_TEST_MODE="$mode" "$BUILDER") >"$CASE_ROOT/build.log" 2>&1; then
        status=0
    else
        status=$?
    fi
    if [ "$status" -ne "$expected" ]; then
        cat "$CASE_ROOT/build.log" >&2
        echo "$case_name: expected $expected, got $status" >&2
        exit 1
    fi
    test ! -e "$CASE_ROOT/build/.bootstrap-lock"
    if [ "$expected" -ne 0 ]; then
        if [ "$previous" = present ]; then
            test "$(cat "$CASE_ROOT/build/zincc")" = 'previous compiler'
            test "$(cat "$CASE_ROOT/build/zinc-driver")" = 'previous driver'
            test "$(cat "$CASE_ROOT/build/zincc.verified")" = 'previous verification snapshot'
            expect_mode 751 "$CASE_ROOT/build/zincc"
            expect_mode 711 "$CASE_ROOT/build/zinc-driver"
            expect_mode 640 "$CASE_ROOT/build/zincc.verified"
        else
            test ! -e "$CASE_ROOT/build/zincc"
            test ! -e "$CASE_ROOT/build/zinc-driver"
            test ! -e "$CASE_ROOT/build/zincc.verified"
        fi
        test ! -e "$CASE_ROOT/build/.selfhost-verified"
    fi
    if [ -n "$fail_rename" ]; then
        grep -F "bootstrap fault: rename $fail_rename ->" "$CASE_ROOT/build.log" >/dev/null
        test ! -e "$CASE_ROOT/build/zincc.previous"
        test ! -e "$CASE_ROOT/build/zinc-driver.previous"
        test ! -e "$CASE_ROOT/build/zincc.verified.previous"
    fi
}

run_case 'normal build' normal 0
SUCCESS_ROOT=$CASE_ROOT
cmp "$BOOTSTRAP_TRACE" "$ROOT/tests/bootstrap/expected.trace"
if cmp -s "$CASE_ROOT/build/zincc-stage1.ll" "$CASE_ROOT/build/zincc-stage2.ll"; then
    echo 'bootstrap test did not exercise the older-seed transition' >&2
    exit 1
fi
cmp "$CASE_ROOT/build/zincc-stage2.ll" "$CASE_ROOT/build/zincc-stage3.ll"
cmp "$CASE_ROOT/build/zincc-stage3.ll" "$CASE_ROOT/build/zincc-stage4.ll"
cmp "$CASE_ROOT/build/zincc" "$CASE_ROOT/build/zincc.verified"
test -x "$CASE_ROOT/build/zincc"
test -x "$CASE_ROOT/build/zinc-driver"
test ! -e "$CASE_ROOT/build/zincc.previous"
test ! -e "$CASE_ROOT/build/zinc-driver.previous"
test ! -e "$CASE_ROOT/build/zincc.verified.previous"

(cd "$CASE_ROOT" && "$SEED_TOOL") > "$CASE_ROOT/export.log"
cmp "$CASE_ROOT/build/zincc" "$CASE_ROOT/bootstrap/seed/zinc-linux-x86_64"
test -x "$CASE_ROOT/bootstrap/seed/zinc-linux-x86_64"
cp "$CASE_ROOT/bootstrap/seed/zinc-linux-x86_64" "$CASE_ROOT/seed.before"
printf 'modified compiler\n' > "$CASE_ROOT/build/zincc"
if (cd "$CASE_ROOT" && "$SEED_TOOL") > "$CASE_ROOT/rejected-export.log" 2>&1; then
    echo 'seed export accepted a compiler that was changed after verification' >&2
    exit 1
fi
grep -F 'compiler differs from the verified binary' "$CASE_ROOT/rejected-export.log" >/dev/null
cmp "$CASE_ROOT/seed.before" "$CASE_ROOT/bootstrap/seed/zinc-linux-x86_64"
test ! -e "$CASE_ROOT/build/.bootstrap-lock"
cp "$CASE_ROOT/build/zincc.verified" "$CASE_ROOT/build/zincc"

run_seed_case() {
    mode=$1
    expected=$2
    previous=$3
    CASE_ROOT="$TEST_ROOT/seed-$mode-$previous"
    mkdir -p "$CASE_ROOT/build" "$CASE_ROOT/bootstrap/seed"
    for file in zincc.verified zincc-stage2.ll zincc-stage3.ll zincc-stage4.ll .selfhost-verified; do
        cp "$SUCCESS_ROOT/build/$file" "$CASE_ROOT/build/$file"
    done
    cp "$CASE_ROOT/build/zincc.verified" "$CASE_ROOT/build/zincc"
    if [ "$previous" = present ]; then
        printf 'previous seed\n' > "$CASE_ROOT/bootstrap/seed/zinc-linux-x86_64"
        printf 'previous manifest\n' > "$CASE_ROOT/bootstrap/seed/manifest.txt"
        chmod 751 "$CASE_ROOT/bootstrap/seed/zinc-linux-x86_64"
        chmod 640 "$CASE_ROOT/bootstrap/seed/manifest.txt"
    fi
    fail_rename=''
    case "$mode" in
        seed-publish-failure) fail_rename=bootstrap/seed/zinc-linux-x86_64.next ;;
        manifest-publish-failure) fail_rename=bootstrap/seed/manifest.txt.next ;;
        manifest-backup-failure) fail_rename=bootstrap/seed/manifest.txt ;;
        manifest-stage-failure) mkdir "$CASE_ROOT/bootstrap/seed/manifest.txt.next" ;;
        seed-stage-failure) mkdir "$CASE_ROOT/bootstrap/seed/zinc-linux-x86_64.next" ;;
        interrupted-publication)
            printf 'interrupted seed\n' > "$CASE_ROOT/bootstrap/seed/zinc-linux-x86_64.previous"
            ;;
    esac
    if (cd "$CASE_ROOT" && LD_PRELOAD="$FAULT_LIBRARY" BOOTSTRAP_FAIL_RENAME_FROM="$fail_rename" "$SEED_TOOL") >"$CASE_ROOT/export.log" 2>&1; then
        status=0
    else
        status=$?
    fi
    if [ "$status" -ne "$expected" ]; then
        cat "$CASE_ROOT/export.log" >&2
        echo "seed-$mode-$previous: expected $expected, got $status" >&2
        exit 1
    fi
    test ! -e "$CASE_ROOT/build/.bootstrap-lock"
    if [ "$expected" -eq 0 ]; then
        cmp "$CASE_ROOT/build/zincc" "$CASE_ROOT/bootstrap/seed/zinc-linux-x86_64"
        grep -F 'verification=linked stage2==stage3==stage4 byte-for-byte' "$CASE_ROOT/bootstrap/seed/manifest.txt" >/dev/null
        test -x "$CASE_ROOT/bootstrap/seed/zinc-linux-x86_64"
    elif [ "$previous" = present ]; then
        test "$(cat "$CASE_ROOT/bootstrap/seed/zinc-linux-x86_64")" = 'previous seed'
        test "$(cat "$CASE_ROOT/bootstrap/seed/manifest.txt")" = 'previous manifest'
        expect_mode 751 "$CASE_ROOT/bootstrap/seed/zinc-linux-x86_64"
        expect_mode 640 "$CASE_ROOT/bootstrap/seed/manifest.txt"
    else
        test ! -e "$CASE_ROOT/bootstrap/seed/zinc-linux-x86_64"
        test ! -e "$CASE_ROOT/bootstrap/seed/manifest.txt"
    fi
    if [ -n "$fail_rename" ]; then
        grep -F "bootstrap fault: rename $fail_rename ->" "$CASE_ROOT/export.log" >/dev/null
        test ! -e "$CASE_ROOT/bootstrap/seed/zinc-linux-x86_64.previous"
        test ! -e "$CASE_ROOT/bootstrap/seed/manifest.txt.previous"
    fi
}

run_seed_case normal 0 present
run_seed_case normal 0 absent
run_seed_case seed-publish-failure 18 present
run_seed_case manifest-publish-failure 19 present
run_seed_case manifest-backup-failure 21 present
run_seed_case manifest-stage-failure 14 present
run_seed_case seed-stage-failure 13 present
run_seed_case manifest-publish-failure 19 absent
run_seed_case interrupted-publication 20 present
test "$(cat "$CASE_ROOT/bootstrap/seed/zinc-linux-x86_64.previous")" = 'interrupted seed'

run_case stage3-mismatch diverge-stage3 90
run_case stage4-mismatch diverge-stage4 91
run_case seed-error seed-failure 42
run_case driver-emit-error driver-emit-failure 43
run_case driver-link-error driver-link-failure 44
run_case compiler-link-error stage2-link-failure 45
run_case compiler-publish-error compiler-publish-failure 16
run_case driver-publish-error driver-publish-failure 17
run_case proof-publish-error proof-publish-failure 15
run_case marker-publish-error marker-publish-failure 18
run_case fresh-build-marker-publish-error marker-publish-failure 18 absent
run_case driver-backup-error driver-backup-failure 20
run_case proof-backup-error proof-backup-failure 20
run_case proof-stage-error proof-stage-failure 15
run_case marker-stage-error marker-stage-failure 18
run_case interrupted-publication interrupted-publication 19
test "$(cat "$CASE_ROOT/build/zincc.previous")" = 'interrupted generation'
run_case missing-module missing-source 10
test ! -s "$BOOTSTRAP_TRACE"
run_case missing-manifest missing-manifest 10
test ! -s "$BOOTSTRAP_TRACE"
cp "$SUCCESS_ROOT/build/zincc-stage2.ll" "$CASE_ROOT/build/zincc-stage2.ll"
cp "$SUCCESS_ROOT/build/zincc-stage3.ll" "$CASE_ROOT/build/zincc-stage3.ll"
cp "$SUCCESS_ROOT/build/zincc-stage4.ll" "$CASE_ROOT/build/zincc-stage4.ll"
if (cd "$CASE_ROOT" && "$SEED_TOOL") > "$CASE_ROOT/rejected-export.log" 2>&1; then
    echo 'seed export accepted a failed build with stale stage artifacts' >&2
    exit 1
fi
grep -F 'successful linked-stage rebuild is required' "$CASE_ROOT/rejected-export.log" >/dev/null
test ! -e "$CASE_ROOT/build/.bootstrap-lock"

# A failed owner releases exclusion, allowing a successful retry in the same tree.
run_case retry-after-error seed-failure 42
(cd "$CASE_ROOT" && ZINC_SEED=./seed CLANG=./clang "$BUILDER") > "$CASE_ROOT/retry.log" 2>&1
test ! -e "$CASE_ROOT/build/.bootstrap-lock"
cmp "$CASE_ROOT/build/zincc" "$CASE_ROOT/build/zincc.verified"
test "$(cat "$CASE_ROOT/build/.selfhost-verified")" = linked-stages-v1

snapshot_locked_tree() {
    cp -Rp "$CASE_ROOT/build" "$CASE_ROOT/build.snapshot"
    cp -Rp "$CASE_ROOT/bootstrap/seed" "$CASE_ROOT/seed.snapshot"
    cp "$CASE_ROOT/trace" "$CASE_ROOT/trace.snapshot"
}

check_locked_tool() {
    program=$1
    log=$2
    if (cd "$CASE_ROOT" && ZINC_SEED=./seed CLANG=./clang "$program") > "$CASE_ROOT/$log" 2>&1; then
        status=0
    else
        status=$?
    fi
    if [ "$status" -ne 22 ]; then
        cat "$CASE_ROOT/$log" >&2
        echo "locked invocation: expected 22, got $status" >&2
        exit 1
    fi
    grep -F 'cannot acquire checkout lock: build/.bootstrap-lock' "$CASE_ROOT/$log" >/dev/null
    diff -r "$CASE_ROOT/build.snapshot" "$CASE_ROOT/build"
    diff -r "$CASE_ROOT/seed.snapshot" "$CASE_ROOT/bootstrap/seed"
    cmp "$CASE_ROOT/trace.snapshot" "$CASE_ROOT/trace"
    test -d "$CASE_ROOT/build/.bootstrap-lock"
    expect_mode 755 "$CASE_ROOT/build/zincc"
    expect_mode 755 "$CASE_ROOT/build/zinc-driver"
}

# A manually held (or stale) lock leaves proof, candidates, and owner evidence intact.
CASE_ROOT="$TEST_ROOT/manually-held-lock"
cp -Rp "$SUCCESS_ROOT" "$CASE_ROOT"
mkdir "$CASE_ROOT/build/.bootstrap-lock"
printf 'held by another operation\n' > "$CASE_ROOT/build/.bootstrap-lock/owner"
snapshot_locked_tree
check_locked_tool "$BUILDER" refused-build.log
check_locked_tool "$SEED_TOOL" refused-export.log
test "$(cat "$CASE_ROOT/build/.bootstrap-lock/owner")" = 'held by another operation'

# Hold an actual owner inside seed emission, then reject both competing entry points.
CASE_ROOT="$TEST_ROOT/overlapping-build"
cp -Rp "$SUCCESS_ROOT" "$CASE_ROOT"
export BOOTSTRAP_TRACE="$CASE_ROOT/trace"
: > "$BOOTSTRAP_TRACE"
HELD_ROOT=$CASE_ROOT
(cd "$CASE_ROOT" && exec env ZINC_SEED=./seed CLANG=./clang BOOTSTRAP_TEST_MODE=hold-seed "$BUILDER") > "$CASE_ROOT/owner-build.log" 2>&1 &
RUNNING_BUILD=$!
attempts=0
while [ ! -f "$CASE_ROOT/build/seed-held" ]; do
    attempts=$((attempts + 1))
    if [ "$attempts" -ge 200 ] || ! kill -0 "$RUNNING_BUILD" 2>/dev/null; then
        cat "$CASE_ROOT/owner-build.log" >&2
        echo 'owner build did not reach the held seed' >&2
        exit 1
    fi
    sleep 0.05
done
snapshot_locked_tree
check_locked_tool "$BUILDER" refused-build.log
check_locked_tool "$SEED_TOOL" refused-export.log
touch "$CASE_ROOT/build/release-seed"
if wait "$RUNNING_BUILD"; then
    RUNNING_BUILD=''
else
    RUNNING_BUILD=''
    cat "$CASE_ROOT/owner-build.log" >&2
    exit 1
fi
test ! -e "$CASE_ROOT/build/.bootstrap-lock"
cmp "$BOOTSTRAP_TRACE" "$ROOT/tests/bootstrap/expected.trace"
cmp "$CASE_ROOT/build/zincc" "$CASE_ROOT/build/zincc.verified"
test "$(cat "$CASE_ROOT/build/.selfhost-verified")" = linked-stages-v1
(cd "$CASE_ROOT" && "$SEED_TOOL") > "$CASE_ROOT/owner-export.log" 2>&1
test ! -e "$CASE_ROOT/build/.bootstrap-lock"

echo 'Linked bootstrap stages, publication rollback, checkout exclusion and seed export checks: passed'
